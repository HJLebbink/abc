# Builds abc.exe with Visual Studio (MSVC), following the official CI recipe.
# See BUILDING-VS-WINDOWS.md. Requires the "Desktop development with C++"
# workload. No external dependencies: winpthreads comes from lib/x86.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File .github\local\vs-build.ps1
#
# Output: vsbuild\bin\abc.exe and vsbuild\bin\pthreadVC2.dll.
[CmdletBinding()]
param(
    # Full path to MSBuild.exe. Auto-detected when omitted.
    [string]$MsBuild
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..\')).Path
Set-Location $root

function Find-MsBuild {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path $vswhere) {
        $found = & $vswhere -latest -products * `
            -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 `
            -find 'MSBuild\Current\Bin\MSBuild.exe' 2>$null | Select-Object -First 1
        if ($found -and (Test-Path $found)) { return $found }
    }
    # vswhere misses some Insider installs; fall back to probing the folders.
    foreach ($sku in Get-ChildItem 'C:/Program Files/Microsoft Visual Studio' -Directory -ErrorAction SilentlyContinue) {
        foreach ($edition in Get-ChildItem $sku.FullName -Directory -ErrorAction SilentlyContinue) {
            $cand = Join-Path $edition.FullName 'MSBuild/Current/Bin/MSBuild.exe'
            if (Test-Path $cand) {
                $vc = Join-Path $edition.FullName 'VC/Tools/MSVC'
                if ((Get-ChildItem $vc -Directory -ErrorAction SilentlyContinue).Count -gt 0) { return $cand }
            }
        }
    }
    throw 'MSBuild.exe with a C++ toolset was not found. Install the VS Desktop C++ workload.'
}

if (-not $MsBuild) { $MsBuild = Find-MsBuild }
Write-Host "MSBuild: $MsBuild"

# 1. Project scaffolding: the solution and exe project are committed under
#    .github/scripts; the lib project is generated from the old abclib.dsp.
Copy-Item .github\scripts\abcspace.sln . -Force
Copy-Item .github\scripts\abcexe.vcxproj . -Force

$dsp = Get-Content abclib.dsp -Raw
$sourceFiles = [regex]::Matches($dsp, 'SOURCE=\.\\([^\r\n]+)') |
    ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
Write-Host "abclib.dsp lists $($sourceFiles.Count) files"

$sourceItems = ''
foreach ($src in $sourceFiles) {
    if ($src -match '^src\\base\\abcc\\.*\.c$') {
        $obj = [System.IO.Path]::GetFileNameWithoutExtension($src)
        $sourceItems += '    <ClCompile Include="' + $src + '"><ObjectFileName>$(IntDir)abcc_' + $obj + '.obj</ObjectFileName></ClCompile>' + "`r`n"
    } elseif ($src -match '^src\\misc\\espresso\\.*\.c$') {
        $obj = [System.IO.Path]::GetFileNameWithoutExtension($src)
        $sourceItems += '    <ClCompile Include="' + $src + '"><ObjectFileName>$(IntDir)espresso_' + $obj + '.obj</ObjectFileName></ClCompile>' + "`r`n"
    } elseif ($src -match '\.(c|cpp|cc)$') {
        $sourceItems += "    <ClCompile Include=`"$src`" />`r`n"
    } elseif ($src -match '\.h$') {
        $sourceItems += "    <ClInclude Include=`"$src`" />`r`n"
    }
}
$template = Get-Content .github\scripts\abclib.vcxproj.template -Raw
Set-Content abclib.vcxproj ($template -replace '\{\{SOURCE_FILES\}\}', $sourceItems) -NoNewline

# The committed projects pin PlatformToolset v143 (VS 2022). VS 2026 does not
# ship that alias; its toolset lives under MSBuild\Microsoft\VC\<ver>\Platforms\
# Win32\PlatformToolsets (for example v145). Rewrite the pin to the installed
# toolset, the same change "Retarget solution" makes in the IDE. When no such
# folder exists (a plain VS 2022 machine), leave the files untouched.
$msbRoot = Split-Path (Split-Path (Split-Path $MsBuild))   # ...\MSBuild
$vcRoot = Join-Path $msbRoot 'Microsoft\VC'
$installed = $null
foreach ($ver in (Get-ChildItem $vcRoot -Directory -Filter 'v*0' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
    $ids = Get-ChildItem (Join-Path $ver.FullName 'Platforms\Win32\PlatformToolsets') -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path (Join-Path $_.FullName 'Toolset.props') } | Sort-Object Name
    if ($ids) { $installed = $ids[-1].Name; break }
}
if ($installed) {
    Write-Host "Retargeting projects to platform toolset $installed"
    foreach ($proj in 'abclib.vcxproj', 'abcexe.vcxproj') {
        (Get-Content $proj -Raw) -replace '<PlatformToolset>v\d+</PlatformToolset>', "<PlatformToolset>$installed</PlatformToolset>" |
            Set-Content $proj -NoNewline
    }
}

# 2. Build. The generated projects default to ReleaseLib\ and ReleaseExe\ in
#    the tree; redirect both to vsbuild\ so the checkout stays clean. The
#    exe project links lib\x86\pthreadVC2.lib, which the repository commits.
if (Test-Path vsbuild) { Remove-Item -Recurse -Force vsbuild }
$buildArgs = @(
    'abcexe.vcxproj', '/m', '/nologo', '/v:m',
    '/p:Configuration=Release', '/p:Platform=Win32',
    '/p:UseMultiToolTask=true', '/p:EnforceProcessCountAcrossBuilds=true',
    "/p:IntDir=$PWD\vsbuild\obj\", "/p:OutDir=$PWD\vsbuild\bin\"
)
$log = Join-Path $env:TEMP 'abc-vsbuild.log'
& $MsBuild @buildArgs '/fl' "/flp:logfile=$log;verbosity=normal"
if ($LASTEXITCODE -ne 0) { throw "MSBuild failed with exit code $LASTEXITCODE (log: $log)" }

# 3. The exe is dynamically linked against winpthreads; ship the DLL beside it.
Copy-Item lib\x86\pthreadVC2.dll vsbuild\bin\ -Force

Write-Host "`nBuilt: $(Resolve-Path vsbuild\bin\abc.exe)"
& vsbuild\bin\abc.exe -c 'help' 2>&1 | Select-Object -First 1
