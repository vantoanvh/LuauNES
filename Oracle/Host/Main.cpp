// NesOracle: runs MesenCE headless on a ROM plus an optional movie and writes a per-frame hash manifest.
//
// Usage: NesOracle <rom> <manifest-out> --frames <count> [--movie <file>] [--region auto|ntsc|pal|dendy]
//                  [--fds-bios <file>] [--studybox-bios <file>] [--epsm-adpcm-rom <file>] [--trace <file> --trace-frames <first>:<last>]
//
// Manifest: header comment lines, then one line per frame in order: "<video-sha1> <level-sha1> <pcm-sha1>", plus
// " epsm=<sha1>" when the ROM has an EPSM and " subvideo=<sha1> sublevel=<sha1> subpcm=<sha1>" for a VS DualSystem.
//  video: SHA1 of the raw 256x240 uint16 PPU buffer at PpuFrameDone (as MesenCE's RecordedRomTest).
//  level: SHA1 of the frame's audio level stream, records of (u64 cpuCycle, u8 channel, i16 level), little-endian.
//  pcm:   SHA1 of the frame's 96kHz left-channel int16 blip_buf output, little-endian.
//  epsm:  SHA1 of the frame's EPSM samples at the OPN's native rate, interleaved left/right int16, little-endian.
//  sub*:  the sub console's streams; its video is its current PPU buffer once the main frame ends (the sub
//         console has then finished the same frame), its audio what its mixer flushed during the main frame.
// A frame's audio is everything the mixer flushed since the previous NesConsole::RunFrame end.

#include "pch.h"
#include <condition_variable>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <mutex>
#include <process.h>
#include "Shared/Emulator.h"
#include "Shared/EmuSettings.h"
#include "Shared/SettingTypes.h"
#include "Shared/NotificationManager.h"
#include "Shared/BaseControlDevice.h"
#include "Shared/BaseControlManager.h"
#include "Shared/SystemActionManager.h"
#include "Shared/Interfaces/IConsole.h"
#include "Shared/Interfaces/IInputProvider.h"
#include "Shared/Interfaces/INotificationListener.h"
#include "Shared/IControllerHub.h"
#include "NES/Input/NesController.h"
#include "NES/NesConsole.h"
#include "NES/BaseNesPpu.h"
#include "NES/NesOracleHooks.h"
#include "Utilities/FolderUtilities.h"
#include "Utilities/VirtualFile.h"
#include "Utilities/sha1.h"
#include "Movie.h"

namespace fs = std::filesystem;

struct Options
{
	string RomPath;
	string ManifestPath;
	string MoviePath;
	string FdsBiosPath;
	string StudyBoxBiosPath;
	string EpsmAdpcmRomPath;
	string TracePath;
	uint32_t FrameCount = 0;
	uint32_t TraceFirstFrame = 0;
	uint32_t TraceLastFrame = 0;
	ConsoleRegion Region = ConsoleRegion::Auto;
};

[[noreturn]] static void Fail(const string& message)
{
	std::cerr << "NesOracle: " << message << std::endl;
	exit(1);
}

static ConsoleRegion ParseRegion(const string& name)
{
	if(name == "auto") return ConsoleRegion::Auto;
	if(name == "ntsc") return ConsoleRegion::Ntsc;
	if(name == "pal") return ConsoleRegion::Pal;
	if(name == "dendy") return ConsoleRegion::Dendy;
	Fail("unknown region " + name);
}

static Options ParseOptions(int argc, char** argv)
{
	if(argc < 3) {
		Fail("usage: NesOracle <rom> <manifest-out> --frames <count> [--movie <file>] [--region auto|ntsc|pal|dendy] [--fds-bios <file>] [--studybox-bios <file>] [--epsm-adpcm-rom <file>] [--trace <file> --trace-frames <first>:<last>]");
	}

	Options options;
	options.RomPath = argv[1];
	options.ManifestPath = argv[2];
	for(int i = 3; i < argc; i += 2) {
		if(i + 1 >= argc) {
			Fail(string("missing value for ") + argv[i]);
		}
		string name = argv[i];
		string value = argv[i + 1];
		if(name == "--frames") {
			options.FrameCount = (uint32_t)std::stoul(value);
		} else if(name == "--movie") {
			options.MoviePath = value;
		} else if(name == "--region") {
			options.Region = ParseRegion(value);
		} else if(name == "--fds-bios") {
			options.FdsBiosPath = value;
		} else if(name == "--studybox-bios") {
			options.StudyBoxBiosPath = value;
		} else if(name == "--epsm-adpcm-rom") {
			options.EpsmAdpcmRomPath = value;
		} else if(name == "--trace") {
			options.TracePath = value;
		} else if(name == "--trace-frames") {
			size_t colon = value.find(':');
			if(colon == string::npos) {
				Fail("--trace-frames expects <first>:<last>");
			}
			options.TraceFirstFrame = (uint32_t)std::stoul(value.substr(0, colon));
			options.TraceLastFrame = (uint32_t)std::stoul(value.substr(colon + 1));
		} else {
			Fail("unknown option " + name);
		}
	}

	if(options.FrameCount == 0) {
		Fail("--frames must be positive");
	}
	return options;
}

class Oracle final : public INotificationListener, public IInputProvider, public INesOracleHooks
{
private:
	Emulator* _emu;
	const Movie& _movie;
	uint32_t _frameCount;
	std::ofstream _manifest;
	std::ofstream _trace;
	uint32_t _traceFirstFrame;
	uint32_t _traceLastFrame;

	uint32_t _completedFrames = 0;
	string _pendingVideoHash;
	vector<uint8_t> _levelStream;
	vector<uint8_t> _pcmStream;
	vector<uint8_t> _epsmStream;
	vector<uint8_t> _subLevelStream;
	vector<uint8_t> _subPcmStream;
	bool _hasEpsm = false;
	uint32_t _lastPollCounter = UINT32_MAX;

	std::mutex _doneLock;
	std::condition_variable _doneSignal;
	bool _done = false;

	template<typename T>
	static void Append(vector<uint8_t>& stream, T value)
	{
		for(size_t i = 0; i < sizeof(T); i++) {
			stream.push_back((uint8_t)((uint64_t)value >> (i * 8)));
		}
	}

	bool IsFinished()
	{
		return _completedFrames >= _frameCount;
	}

public:
	Oracle(Emulator* emu, const Movie& movie, const Options& options) : _emu(emu), _movie(movie)
	{
		_frameCount = options.FrameCount;
		_traceFirstFrame = options.TraceFirstFrame;
		_traceLastFrame = options.TraceLastFrame;

		_manifest.open(options.ManifestPath, std::ios::out | std::ios::trunc | std::ios::binary);
		if(!_manifest) {
			Fail("cannot write " + options.ManifestPath);
		}
		_manifest << "# rom " << SHA1::GetHash(options.RomPath) << "\n";
		_manifest << "# movie " << (options.MoviePath.empty() ? string("none") : SHA1::GetHash(options.MoviePath)) << "\n";
		_manifest << "# frames " << _frameCount << "\n";

		if(!options.TracePath.empty()) {
			_trace.open(options.TracePath, std::ios::out | std::ios::trunc | std::ios::binary);
			if(!_trace) {
				Fail("cannot write " + options.TracePath);
			}
		}
	}

	void WaitUntilDone()
	{
		std::unique_lock<std::mutex> lock(_doneLock);
		_doneSignal.wait(lock, [this] { return _done; });
	}

	void ProcessNotification(ConsoleNotificationType type, void* parameter) override
	{
		if(type == ConsoleNotificationType::AfterInitConsole) {
			//The control manager is rebuilt on every load and power cycle
			BaseControlManager* controlManager = _emu->GetConsole()->GetControlManager();
			_emu->RegisterInputProvider(this);
			if(_lastPollCounter != UINT32_MAX) {
				controlManager->SetPollCounter(_lastPollCounter + 1);
			}
		} else if(type == ConsoleNotificationType::PpuFrameDone && !IsFinished()) {
			PpuFrameInfo frame = _emu->GetPpuFrame();
			_pendingVideoHash = SHA1::GetHash(frame.FrameBuffer, frame.FrameBufferSize);
		}
	}

	bool SetInput(BaseControlDevice* device) override
	{
		uint32_t row = _emu->GetConsole()->GetControlManager()->GetPollCounter();
		_lastPollCounter = row;
		if(row >= _movie.Rows.size()) {
			return true;
		}

		const MovieRow& input = _movie.Rows[row];
		uint8_t port = device->GetPort();
		if(port == BaseControlDevice::ConsoleInputPort) {
			device->SetBitValue(SystemActionManager::Buttons::ResetButton, (input.System & MovieSystemReset) != 0);
			device->SetBitValue(SystemActionManager::Buttons::PowerButton, (input.System & MovieSystemPower) != 0);
			return true;
		}

		int slot = port < 2 ? port : (port == BaseControlDevice::ExpDevicePort ? 2 : -1);
		if(slot < 0) {
			return true;
		}
		MovieDevice type = slot < 2 ? _movie.Ports[slot] : _movie.Expansion;
		const vector<uint8_t>& record = input.Devices[slot];
		switch(type) {
			case MovieDevice::Controller:
				SetControllerButtons(device, record[0]);
				break;

			case MovieDevice::FourScore: {
				IControllerHub* hub = dynamic_cast<IControllerHub*>(device);
				for(int i = 0; i < 4; i++) {
					SetControllerButtons(hub->GetController(i).get(), record[i]);
				}
				hub->RefreshHubState();
				break;
			}

			case MovieDevice::Zapper:
				//Zapper::Buttons::Fire is bit 0
				if(record[1] < 240) {
					device->SetCoordinates({ (int16_t)record[0], (int16_t)record[1] });
				} else {
					device->SetCoordinates({ -1, -1 });
				}
				device->SetBitValue(0, (record[2] & 0x01) != 0);
				break;

			case MovieDevice::Arkanoid:
				//The movement (SetMovement after ClearState), ArkanoidController::Buttons::Fire is bit 0
				device->SetCoordinates({ (int16_t)(record[0] | (record[1] << 8)), 0 });
				device->SetBitValue(0, (record[2] & 0x01) != 0);
				break;

			default:
				break;
		}
		return true;
	}

	static void SetControllerButtons(BaseControlDevice* device, uint8_t buttons)
	{
		device->SetBitValue(NesController::Buttons::A, (buttons & 0x01) != 0);
		device->SetBitValue(NesController::Buttons::B, (buttons & 0x02) != 0);
		device->SetBitValue(NesController::Buttons::Select, (buttons & 0x04) != 0);
		device->SetBitValue(NesController::Buttons::Start, (buttons & 0x08) != 0);
		device->SetBitValue(NesController::Buttons::Up, (buttons & 0x10) != 0);
		device->SetBitValue(NesController::Buttons::Down, (buttons & 0x20) != 0);
		device->SetBitValue(NesController::Buttons::Left, (buttons & 0x40) != 0);
		device->SetBitValue(NesController::Buttons::Right, (buttons & 0x80) != 0);
	}

	void OnAudioLevel(bool isSubConsole, uint64_t cpuCycle, uint32_t channel, int16_t level) override
	{
		if(IsFinished()) {
			return;
		}
		vector<uint8_t>& stream = isSubConsole ? _subLevelStream : _levelStream;
		Append<uint64_t>(stream, cpuCycle);
		Append<uint8_t>(stream, (uint8_t)channel);
		Append<int16_t>(stream, level);
	}

	void OnAudioSamples(bool isSubConsole, const int16_t* samples, size_t sampleCount) override
	{
		if(IsFinished()) {
			return;
		}
		vector<uint8_t>& stream = isSubConsole ? _subPcmStream : _pcmStream;
		for(size_t i = 0; i < sampleCount; i++) {
			Append<int16_t>(stream, samples[i * 2]);
		}
	}

	void OnEpsmCreated(bool isSubConsole) override
	{
		if(!isSubConsole) {
			_hasEpsm = true;
		}
	}

	void OnEpsmSample(bool isSubConsole, int16_t left, int16_t right) override
	{
		if(isSubConsole || IsFinished()) {
			return;
		}
		Append<int16_t>(_epsmStream, left);
		Append<int16_t>(_epsmStream, right);
	}

	void OnFrameEnd() override
	{
		if(IsFinished()) {
			return;
		}

		_manifest << _pendingVideoHash << " " << SHA1::GetHash(_levelStream) << " " << SHA1::GetHash(_pcmStream);
		if(_hasEpsm) {
			_manifest << " epsm=" << SHA1::GetHash(_epsmStream);
		}
		NesConsole* subConsole = ((NesConsole*)_emu->GetConsole().get())->GetVsSubConsole();
		if(subConsole) {
			uint8_t* subFrame = (uint8_t*)subConsole->GetPpu()->GetScreenBuffer(false);
			_manifest << " subvideo=" << SHA1::GetHash(subFrame, 256 * 240 * sizeof(uint16_t));
			_manifest << " sublevel=" << SHA1::GetHash(_subLevelStream) << " subpcm=" << SHA1::GetHash(_subPcmStream);
		}
		_manifest << "\n";
		_levelStream.clear();
		_pcmStream.clear();
		_epsmStream.clear();
		_subLevelStream.clear();
		_subPcmStream.clear();
		_completedFrames++;

		if(IsFinished()) {
			_manifest.flush();
			_trace.flush();
			std::lock_guard<std::mutex> lock(_doneLock);
			_done = true;
			_doneSignal.notify_all();
		}
	}

	void OnCpuInstruction(bool isSubConsole, uint64_t cycle, uint16_t pc, uint8_t a, uint8_t x, uint8_t y, uint8_t sp, uint8_t ps, int32_t scanline, uint32_t dot) override
	{
		if(!_trace.is_open() || isSubConsole || _completedFrames < _traceFirstFrame || _completedFrames > _traceLastFrame) {
			return;
		}
		char line[96];
		snprintf(line, sizeof(line), "%llu %04X %02X %02X %02X %02X %02X %d %u\n", (unsigned long long)cycle, pc, a, x, y, sp, ps, scanline, dot);
		_trace << line;
	}
};

static void ConfigureSettings(EmuSettings* settings, const Options& options, const Movie& movie)
{
	settings->SetFlag(EmulationFlags::TestMode);
	settings->GetEmulationConfig().RunAheadFrames = 0;

	PreferencesConfig& preferences = settings->GetPreferences();
	preferences.AutoSaveStateDelay = 0;
	preferences.RewindBufferSize = 0;

	// The NSF player's switch to the next track after 3 s of silence runs on the video decoder thread (not
	// deterministic) and is a player UI feature, not emulation
	settings->GetAudioConfig().AudioPlayerAutoDetectSilence = false;

	NesConfig& nes = settings->GetNesConfig();
	nes.RamPowerOnState = RamState::AllZeros;
	nes.RemoveSpriteLimit = false;
	nes.EnableHdPacks = false;
	nes.AutoConfigureInput = false;
	nes.Region = options.Region;
	for(uint32_t& volume : nes.ChannelVolumes) {
		volume = 100;
	}

	ControllerConfig* ports[2] = { &nes.Port1, &nes.Port2 };
	for(int i = 0; i < 2; i++) {
		switch(movie.Ports[i]) {
			case MovieDevice::None: ports[i]->Type = ControllerType::None; break;
			case MovieDevice::Controller: ports[i]->Type = ControllerType::NesController; break;
			case MovieDevice::Zapper: ports[i]->Type = ControllerType::NesZapper; break;
			case MovieDevice::Arkanoid: ports[i]->Type = ControllerType::NesArkanoidController; break;
			case MovieDevice::FourScore:
				if(i != 0) {
					Fail("a Four Score must be on port 1");
				}
				ports[i]->Type = ControllerType::FourScore;
				for(ControllerConfig& subPort : nes.Port1SubPorts) {
					subPort.Type = ControllerType::NesController;
				}
				break;
		}
	}
	switch(movie.Expansion) {
		case MovieDevice::None: nes.ExpPort.Type = ControllerType::None; break;
		case MovieDevice::Zapper: nes.ExpPort.Type = ControllerType::FamicomZapper; break;
		case MovieDevice::Arkanoid: nes.ExpPort.Type = ControllerType::FamicomArkanoidController; break;
		default: Fail("unsupported expansion port device");
	}
}

static fs::path CreateHomeFolder(const Options& options, const fs::path& repoDir)
{
	fs::path home = fs::temp_directory_path() / ("NesOracle-" + std::to_string(_getpid()));
	fs::remove_all(home);
	fs::create_directories(home / "Firmware");

	fs::path database = repoDir / "Reference" / "UI" / "Dependencies" / "MesenNesDB.txt";
	if(!fs::exists(database)) {
		Fail("game database not found at " + database.string());
	}
	fs::copy_file(database, home / "MesenNesDB.txt");

	if(!options.FdsBiosPath.empty()) {
		fs::copy_file(options.FdsBiosPath, home / "Firmware" / "disksys.rom");
	}
	if(!options.StudyBoxBiosPath.empty()) {
		fs::copy_file(options.StudyBoxBiosPath, home / "Firmware" / "StudyBox.bin");
	}
	if(!options.EpsmAdpcmRomPath.empty()) {
		fs::copy_file(options.EpsmAdpcmRomPath, home / "Firmware" / "ymf288_adpcm_rom.bin");
	}
	return home;
}

int main(int argc, char** argv)
{
	Options options = ParseOptions(argc, argv);
	Movie movie = options.MoviePath.empty() ? Movie::Empty() : Movie::Load(options.MoviePath);
	if(!options.MoviePath.empty() && movie.Region != ConsoleRegion::Auto && options.Region == ConsoleRegion::Auto) {
		options.Region = movie.Region;
	}

	//The executable lives in <repo>/Oracle/bin
	fs::path repoDir = fs::absolute(argv[0]).parent_path().parent_path().parent_path();
	fs::path home = CreateHomeFolder(options, repoDir);
	FolderUtilities::SetHomeFolder(home.string());

	unique_ptr<Emulator> emu(new Emulator());
	emu->Initialize(false);
	ConfigureSettings(emu->GetSettings(), options, movie);

	shared_ptr<Oracle> oracle(new Oracle(emu.get(), movie, options));
	NesOracleHooksInstance = oracle.get();
	emu->GetNotificationManager()->RegisterNotificationListener(oracle);

	emu->Lock();
	if(!emu->LoadRom(VirtualFile(options.RomPath), VirtualFile())) {
		emu->Unlock();
		Fail("failed to load " + options.RomPath);
	}
	emu->GetSettings()->SetFlag(EmulationFlags::MaximumSpeed);
	emu->Unlock();
	emu->Resume();

	oracle->WaitUntilDone();

	emu->Stop(false, true, false);
	NesOracleHooksInstance = nullptr;
	emu->Release();

	std::error_code ignored;
	fs::remove_all(home, ignored);
	return 0;
}
