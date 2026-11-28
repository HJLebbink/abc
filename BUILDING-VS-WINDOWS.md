# Building abc.exe on Windows with Visual Studio

This build follows the same recipe as the official CI workflow
`.github/workflows/build-windows.yml`. It needs only Visual Studio with the
"Desktop development with C++" workload. It needs no CMake, no external
libraries, and no network access, because the winpthreads import library and
DLL are committed under `lib/x86` and `lib/x64`.

## Quick start

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .github\local\vs-build.ps1
```

The result appears at `vsbuild\bin\abc.exe`, together with the
`pthreadVC2.dll` it needs. The script prints the version banner when it
finishes; a current build says `UC Berkeley, ABC 1.01 (compiled <date> ...)`.

## What the script does

1. Finds `MSBuild.exe`. It asks `vswhere` first. Some Insider installs are
   invisible to `vswhere`, so the script then probes
   `C:\Program Files\Microsoft Visual Studio\*\*\MSBuild\Current\Bin\MSBuild.exe`
   and checks that a C++ toolset folder exists under `VC\Tools\MSVC`.
2. Copies `abcspace.sln` and `abcexe.vcxproj` from `.github\scripts` into the
   repository root. These are the files CI uses.
3. Generates `abclib.vcxproj`. The library project exists only in the legacy
   Word format `abclib.dsp`. The script reads its `SOURCE=.\...` lines and
   fills `.github\scripts\abclib.vcxproj.template`. Files under
   `src\misc\espresso` and `src\base\abcc` get a per-file `ObjectFileName`,
   because those folders hold same-named `.c` files that would otherwise
   overwrite each other's objects.
4. Builds `abcexe.vcxproj` in `Release|Win32` with `/p:UseMultiToolTask=true`.
   `IntDir` and `OutDir` are overridden to `vsbuild\obj\` and `vsbuild\bin\`.
   The project files default these to `ReleaseLib\` and `ReleaseExe\` in the
   source tree; the override keeps the checkout clean. The exe project links
   `lib\x86\pthreadVC2.lib` through a project reference to the generated
   `abclib.vcxproj`, so building the exe project builds the library first.
5. Copies `lib\x86\pthreadVC2.dll` next to `abc.exe`. The exe loads winpthreads
   at startup and fails with "the code execution cannot proceed because
   pthreadVC2.dll was not found" when the DLL is not beside it or on `PATH`.

## Notes

- The committed projects pin platform toolset `v143` (Visual Studio 2022),
  which Visual Studio 2026 no longer offers. The build script reads the
  installed toolset from `MSBuild\Microsoft\VC\<ver>\Platforms\Win32\
  PlatformToolsets` (VS 2026 ships `v145` there) and rewrites the pin in the
  two project copies in the repository root. This is the same change the IDE
  makes under "Retarget solution". On a plain VS 2022 install the script
  finds nothing to rewrite and the files build unchanged. The files under
  `.github\scripts` stay untouched, so the CI workflow keeps building with
  VS 2022 on GitHub.
- The build is 32-bit, exactly like CI. That suits ABC's normal workloads.
  For a 64-bit build, add an `x64` configuration to the two `.vcxproj` files
  and switch the link dependency to `lib\x64\pthreadVC2.lib`.
- `abc.exe` prints three `Cannot open file "abc.rc"` lines at startup. These
  are harmless. Create an empty `abc.rc` beside the exe to silence them.
- Do not build ABC on Windows through the top-level `CMakeLists.txt`. It
  extracts compiler flags and the source list by running GNU `make` with a
  `cmake_info` target, and that path calls `uname`, which does not exist on a
  plain Windows machine. The MSBuild path above avoids `make` entirely.
- A prebuilt exe from the CI artifact `package-windows` also works, but the
  artifact ships `abc.exe` alone. Copy `lib\x86\pthreadVC2.dll` from this
  repository into the folder that holds the downloaded exe.
- `vsbuild/`, the three generated project files in the root, and object files
  are ignored by `.gitignore` entries added with this document.

## Verifying the result

```powershell
vsbuild\bin\abc.exe -c "help"          # prints the banner, then command help
vsbuild\bin\abc.exe -c "xagg"          # XOR/AIG minimization command exists
```

`xagg` (XOR packet minimization) exists only in builds from 2019 or later.
Old stand-alone binaries, such as the 2011 `abc10216.exe`, predate it.

## Use for the GF(2^8) encode networks

The reedsolomon `_gen/gf256` project writes the row phase of its coefficient-bit
encoder as AIGER (each GF(2) XOR becomes the three-AND XOR pattern). Feed it to
ABC to minimize XOR gates and to certify equivalence against a reference net:

```text
read net.aig
strash
scorr
dc2
strash
print_stats        # compare the AND count; each XOR costs 3 ANDs
&cec net_ref.aig   # equivalence check against the golden network
```

Verified with this script and MSVC 14.51 (VS 2026 Insider): the banner reports
a current compile date and `xagg` is available.
