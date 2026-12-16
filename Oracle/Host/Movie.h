#pragma once
#include "pch.h"
#include "Shared/SettingTypes.h"

//Reader for the project movie format (see docs/movie-format.md)

enum class MovieDevice : uint8_t
{
	None = 0,
	Controller = 1,
	Zapper = 2,
	Arkanoid = 3,
	FourScore = 4,
};

constexpr uint8_t MovieSystemReset = 0x01;
constexpr uint8_t MovieSystemPower = 0x02;

struct MovieRow
{
	uint8_t System = 0;
	vector<uint8_t> Devices[3];
};

struct Movie
{
	ConsoleRegion Region = ConsoleRegion::Auto;
	MovieDevice Ports[2] = { MovieDevice::Controller, MovieDevice::Controller };
	MovieDevice Expansion = MovieDevice::None;
	uint8_t RomSha1[20] = {};
	vector<MovieRow> Rows;

	static size_t RecordSize(MovieDevice device)
	{
		switch(device) {
			case MovieDevice::None: return 0;
			case MovieDevice::Controller: return 1;
			case MovieDevice::Zapper: return 3;
			case MovieDevice::Arkanoid: return 3;
			case MovieDevice::FourScore: return 4;
		}
		throw std::runtime_error("unknown movie device");
	}

	static Movie Empty()
	{
		return Movie();
	}

	static Movie Load(const string& path)
	{
		std::ifstream file(path, std::ios::binary);
		vector<uint8_t> data((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
		constexpr size_t HeaderSize = 36;
		if(data.size() < HeaderSize || memcmp(data.data(), "NESM", 4) != 0 || data[4] != 1) {
			throw std::runtime_error("not a version 1 movie: " + path);
		}

		Movie movie;
		movie.Region = (ConsoleRegion)data[5];
		movie.Ports[0] = (MovieDevice)data[6];
		movie.Ports[1] = (MovieDevice)data[7];
		movie.Expansion = (MovieDevice)data[8];
		uint32_t rowCount = data[12] | (data[13] << 8) | (data[14] << 16) | ((uint32_t)data[15] << 24);
		memcpy(movie.RomSha1, data.data() + 16, 20);

		MovieDevice devices[3] = { movie.Ports[0], movie.Ports[1], movie.Expansion };
		size_t rowSize = 1 + RecordSize(devices[0]) + RecordSize(devices[1]) + RecordSize(devices[2]);
		if(data.size() != HeaderSize + rowSize * rowCount) {
			throw std::runtime_error("movie size does not match its row count: " + path);
		}

		size_t offset = HeaderSize;
		movie.Rows.resize(rowCount);
		for(MovieRow& row : movie.Rows) {
			row.System = data[offset++];
			for(int i = 0; i < 3; i++) {
				size_t size = RecordSize(devices[i]);
				row.Devices[i].assign(data.begin() + offset, data.begin() + offset + size);
				offset += size;
			}
		}
		return movie;
	}
};
