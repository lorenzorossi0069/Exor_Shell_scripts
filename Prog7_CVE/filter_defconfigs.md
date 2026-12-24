# filter_defconfigs.sh — design notes

Notes for (re)producing `filter_defconfigs.sh`, the script that filters the stderr log of a
full rebuild (`nightRebuildToFindObjects.sh`) and keeps only the defconfigs that built cleanly.

## Purpose

`nightRebuildToFindObjects.sh` builds every `_defconfig` of each kernel tree and sends to stderr
a `build for <tree> <arch>` line before the builds of each tree, and a `using <defconfig>` line
before each build, followed by the warnings and errors of that build.
The filter reduces this log to the list of defconfigs that build without errors (warnings are allowed), so we know which
configs can be used to check which objects are built, grouped under the `build for` headers.

## Usage

```sh
./filter_defconfigs.sh [-l] [-n] logfile
```

The result is saved next to the input, with `_FILTERED` added before the extension
(see requirement 5); the script prints `Saved to <file>`.

| Option      | Meaning |
|-------------|---------|
| `-l`        | accepted and ignored: lenient filtering (requirement 3) is now the only behaviour; kept so old command lines still work |
| `-n`        | print only the defconfig names (without `using ` and without the line-number prefix); `build for` lines are printed unchanged |
| `-h`        | usage |

## Requirements

1. **Input lines** may have an optional `NN:` line-number prefix (e.g. from `grep -n` or an
   editor export), followed by optional blanks.
2. **Block:** a `using <defconfig>` line starts a block. It ends at the next `using` line, at the
   next `build for` line, or at end of file.
3. **Keeping a defconfig:** its `using` line is kept unless a line of its block contains the
   whole word `error` (case-insensitive; `error` inside an identifier such as `my_error_x` does
   not count). Warnings and any other lines do not discard it.
   (This was the `-l` lenient mode; the user asked to make it the default. The old strict mode,
   which discarded a defconfig on any non-empty line in its block, was removed.)

   Only kept `using` lines and every line starting with `build for` (after the optional `NN:`
   prefix and blanks; `FAST build for` does not count) are written to the output; every other
   line is dropped. Each `build for` line is preceded by a blank line, except when it is the
   first line of the output.
4. **Order** of the output is the order of the input.
5. **Output file:** always written, in the same folder as the input, named as the input with
   `_FILTERED` inserted before the last extension:
   `logs/build.log` → `logs/build_FILTERED.log`, `a.tar.gz` → `a.tar_FILTERED.gz`,
   `build` → `build_FILTERED`. A leading dot is not an extension (`.log` → `.log_FILTERED`).
   An existing output file is overwritten; if `awk` fails the partial file is removed.
   There is no `-o` option and nothing is printed to stdout except `Saved to <file>`
   (the user asked to remove `-o`, which used to choose the file, with stdout as the default).
6. **Tools:** POSIX `sh` and `awk` only. The input file must be readable, otherwise exit with
   an error (a directory is also refused).

## Example

Input `build.log`:
```
build for imx arm64
using a_defconfig
using b_defconfig
drivers/foo.c:12: error: ...
using c_defconfig
drivers/bar.c:7: warning: unused variable 'x'
build for imx arm32
12:using d_defconfig
```

`build_FILTERED.log`:
```
build for imx arm64
using a_defconfig
using c_defconfig

build for imx arm32
12:using d_defconfig
```

With `-n`: `build for imx arm64`, `a_defconfig`, `c_defconfig`, `build for imx arm32`,
`d_defconfig`.

## Related

`filter_defconfigs.py` is an older Python version of the same filter (`--lenient`,
`--names-only`, `-o`).
