#!/bin/sh
# Regenerates Oracle/Mesen.patch from the edited build copy (Oracle/build/src) against Reference/.
cd "$(dirname "$0")/.." || exit 1
Out=Oracle/Mesen.patch
: > "$Out"
for File in Core/NES/NesSoundMixer.cpp Core/NES/NesConsole.cpp Core/NES/NesCpu.cpp Core/NES/Epsm.cpp \
	Core/NES/NesPpu.cpp Core/NES/NesPpu.h Core/NES/BaseNesPpu.h Core/NES/BaseMapper.h \
	Core/NES/APU/ApuTimer.h Core/NES/APU/DeltaModulationChannel.cpp; do
	diff -u --label "a/$File" --label "b/$File" "Reference/$File" "Oracle/build/src/$File" >> "$Out"
done
diff -u --label /dev/null --label b/Core/NES/NesOracleHooks.h /dev/null Oracle/build/src/Core/NES/NesOracleHooks.h >> "$Out"
exit 0
