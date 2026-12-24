#!/usr/bin/env python3
"""
Filter an accumulated kernel-build log, keeping only the "using <defconfig>"
lines whose build produced no output (i.e. the next line is another
"using ..." line, or end of file).

Example input:
    53:using us04_defconfig
    90:using us04_fastboot_defconfig
    91:drivers/foo.c:12: error: ...
    172:using us04_secure_defconfig

Output:
    53:using us04_defconfig
    172:using us04_secure_defconfig

Usage:
    filter_defconfigs.py onlyUsed_defconfig.npp                  # print to stdout
    filter_defconfigs.py onlyUsed_defconfig.npp -o good.txt      # write to file
    filter_defconfigs.py onlyUsed_defconfig.npp --names-only     # only the defconfig names
    filter_defconfigs.py onlyUsed_defconfig.npp --lenient        # invalid only if block has "error"
"""
import argparse
import re
import sys

USING_RE = re.compile(r'^(?:\d+:)?\s*using\s+(\S+)')
ERROR_RE = re.compile(r'\berror\b', re.IGNORECASE)


def parse_blocks(lines):
    """Yield (using_line, defconfig_name, following_lines) for each 'using' block."""
    current = None
    for raw in lines:
        line = raw.rstrip('\n')
        m = USING_RE.match(line)
        if m:
            if current:
                yield current
            current = (line, m.group(1), [])
        elif current:
            current[2].append(line)
    if current:
        yield current


def is_valid(block_body, lenient):
    if lenient:
        return not any(ERROR_RE.search(l) for l in block_body)
    # strict: any non-empty line after "using" means the build failed
    return not any(l.strip() for l in block_body)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('logfile', help="accumulated build log ('-' for stdin)")
    ap.add_argument('-o', '--output', help='output file (default: stdout)')
    ap.add_argument('--names-only', action='store_true',
                    help='print only the defconfig name, without "NN:using"')
    ap.add_argument('--lenient', action='store_true',
                    help='discard a defconfig only if its block contains "error"')
    args = ap.parse_args()

    src = sys.stdin if args.logfile == '-' else open(args.logfile, encoding='utf-8',
                                                     errors='replace')
    with src:
        good = [(line, name) for line, name, body in parse_blocks(src)
                if is_valid(body, args.lenient)]

    out = open(args.output, 'w', encoding='utf-8') if args.output else sys.stdout
    with out:
        for line, name in good:
            out.write((name if args.names_only else line) + '\n')


if __name__ == '__main__':
    main()