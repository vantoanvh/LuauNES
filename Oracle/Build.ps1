# Builds the MesenCE oracle: syncs the reference sources into Oracle/build/src, applies Mesen.patch,
# builds the Core/Utilities/Lua/SevenZip static libraries, then compiles and links the oracle host.
param(
	[switch]$HostOnly
)

$ErrorActionPreference = 'Stop'

$OracleDir = $PSScriptRoot
$RepoDir = Split-Path $OracleDir -Parent
$ReferenceDir = Join-Path $RepoDir 'Reference'
$SourceDir = Join-Path $OracleDir 'build\src'
$HostObjDir = Join-Path $OracleDir 'build\host'
$BinDir = Join-Path $OracleDir 'bin'
$LibDir = Join-Path $SourceDir 'bin\win-x64\Release'
$VsDir = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property installationPath
$MsBuild = Join-Path $VsDir 'MSBuild\Current\Bin\MSBuild.exe'
$VcVars = Join-Path $VsDir 'VC\Auxiliary\Build\vcvars64.bat'
$Projects = 'Core', 'Utilities', 'Lua', 'SevenZip'

if (-not $HostOnly) {
	foreach ($Project in $Projects) {
		robocopy (Join-Path $ReferenceDir $Project) (Join-Path $SourceDir $Project) /E /XD obj /NFL /NDL /NJH /NJS /NP | Out-Null
		if ($LASTEXITCODE -ge 8) { throw "robocopy failed for $Project" }
	}

	$HooksHeader = Join-Path $SourceDir 'Core\NES\NesOracleHooks.h'
	if (Test-Path $HooksHeader) { Remove-Item $HooksHeader }
	git -C $SourceDir apply --whitespace=nowarn (Join-Path $OracleDir 'Mesen.patch')
	if ($LASTEXITCODE -ne 0) { throw 'Mesen.patch failed to apply' }

	# Newer MSVC toolsets add warnings that MesenCE's warnings-as-errors setting rejects
	$env:_CL_ = '/WX-'
	foreach ($Project in $Projects) {
		$ProjectFile = Join-Path $SourceDir "$Project\$Project.vcxproj"
		& $MsBuild $ProjectFile /m /nologo /v:minimal /p:Configuration=Release /p:Platform=x64 /p:PlatformToolset=v145 "/p:SolutionDir=$SourceDir\"
		if ($LASTEXITCODE -ne 0) { throw "msbuild failed for $Project" }
	}
	Remove-Item Env:_CL_
}

New-Item -ItemType Directory -Force $HostObjDir, $BinDir | Out-Null
$HostSources = (Get-ChildItem (Join-Path $OracleDir 'Host') -Filter *.cpp).FullName -join ' '
$Libs = ($Projects | ForEach-Object { "`"$LibDir\$_.lib`"" }) -join ' '
$SystemLibs = 'ws2_32.lib winmm.lib ole32.lib oleaut32.lib user32.lib shell32.lib advapi32.lib'
$Compile = "cl /nologo /std:c++17 /O2 /GL /MT /EHsc /DWIN32 /DNDEBUG /D_CONSOLE /I`"$SourceDir`" /I`"$SourceDir\Core`" /Fo`"$HostObjDir\\`" $HostSources /Fe`"$BinDir\NesOracle.exe`" /link /LTCG $Libs $SystemLibs"
cmd /c "`"$VcVars`" >nul && $Compile"
if ($LASTEXITCODE -ne 0) { throw 'host build failed' }
Write-Host "Built $BinDir\NesOracle.exe"
