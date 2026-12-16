--!optimize 2
--!native

--[[
	CPU address space handlers, the registration half of MesenCE's NesMemoryManager: one read and one
	write handler per address. The CPU decodes internal RAM (and plain PRG reads) itself and owns the
	open bus; unregistered addresses read the open bus and ignore writes.
]]

export type Bus = {
	ReadHandlers: { [number]: (Address: number) -> number },
	WriteHandlers: { [number]: (Address: number, Value: number) -> () },
	InternalRam: buffer,
	InternalRamMask: number,
	RegisterRead: (StartAddress: number, EndAddress: number, Handler: (Address: number) -> number) -> (),
	RegisterWrite: (StartAddress: number, EndAddress: number, Handler: (Address: number, Value: number) -> ()) -> (),
}

const function NewBus(InternalRamSize: number, ReadOpenBus: (Address: number) -> number): Bus
	const ReadHandlers: { [number]: (Address: number) -> number } = {}
	const WriteHandlers: { [number]: (Address: number, Value: number) -> () } = {}

	const function IgnoreWrite(_Address: number, _Value: number)
		return
	end

	for Address = 0, 0xFFFF do
		ReadHandlers[Address] = ReadOpenBus
		WriteHandlers[Address] = IgnoreWrite
	end

	const function RegisterRead(StartAddress: number, EndAddress: number, Handler: (Address: number) -> number)
		for Address = StartAddress, EndAddress do
			ReadHandlers[Address] = Handler
		end
	end

	const function RegisterWrite(StartAddress: number, EndAddress: number, Handler: (Address: number, Value: number) -> ())
		for Address = StartAddress, EndAddress do
			WriteHandlers[Address] = Handler
		end
	end

	return {
		ReadHandlers = ReadHandlers,
		WriteHandlers = WriteHandlers,
		InternalRam = buffer.create(InternalRamSize),
		InternalRamMask = InternalRamSize - 1,
		RegisterRead = RegisterRead,
		RegisterWrite = RegisterWrite,
	}
end

return NewBus
