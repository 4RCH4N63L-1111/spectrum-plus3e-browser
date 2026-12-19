# +3e Browser

A program browser and launcher for the Sinclair ZX Spectrum +3e. It finds the +3DOS partitions on an SD card or
hard disk, mounts them, and lists and launches the BASIC programs and `.Z80` and `.SNA` snapshots on them.

**Download:** [`dist/p3e-browser.dsk`](dist/p3e-browser.dsk), a ready-made +3 disk image.

![Browser](screenshots/browser.png)

## What you need

- A Spectrum +3 or +2A with the [+3e ROMs](https://worldofspectrum.org/zxplus3e/p3eroms.html) (v1.43 is the version tested).
- An SD card or hard disk interface that your +3e ROMs are built for, such as ZXMMC or DivMMC.
- A way to load the disk image once: a floppy disk written from it, or a Gotek. A machine without a floppy drive
  needs the files put on the card from a PC instead, see [Adding games](#adding-games).

**Tested so far, all in emulation with the genuine +3e v1.43 ROMs:** SD cards on ZXMMC and DivMMC, and hard disks or
CompactFlash on divIDE, the simple 8-bit IDE interface, ZXCF, ZXCF+ and ZXATASP. The other interfaces use the same +3e
commands and ROM calls but have not been tested. The browser's messages say "card" for a hard disk too. It has not been
tried on a physical +3e.

## Trying it from floppy

Put the disk in drive A:, choose **Loader** from the +3e menu and press ENTER. The browser starts by itself.

## Installing on an SD card or hard disk

Choose **+3 BASIC** from the menu and type the commands below, pressing ENTER after each. They are the same for an
SD card and a hard disk. Keep the browser disk in drive A:.

### 1. Format the card or disk (new ones only)

> **This wipes everything on it.** Skip this step if it already has +3e partitions: `CAT TAB` lists them.

    FORMAT TO 0,63

Press `Y` when asked. `0` is the first card or master drive (`1` is the second card or slave), and `63` is the highest
partition number allowed. The size of the disk is detected for you. With the simple 8-bit IDE interface, only half of
a hard disk's stated capacity can be used.

### 2. Create a partition and give it a drive letter

    NEW DATA "Games",16
    MOVE "C:" IN "Games" ASN

The size is in megabytes, from 1 to 16. `ASN` makes the letter permanent. For the second drive, put `1>` in front
of the name: `"1>Games"`.

If you already have a partition with a permanent letter, use that and skip this step.

### 3. Copy the browser to it

    COPY "A:DISK" TO "C:DISK"
    COPY "A:BROWSER.BIN" TO "C:BROWSER.BIN"

`COPY` replaces files of the same name without asking, so check with `CAT "C:"` first that the partition has no other
`DISK` file. To update the browser later, repeat just this step.

### 4. Make Loader start it

    LOAD "C:" ASN

This makes C: the permanent default drive. From now on, switch on, choose **Loader** and press ENTER; no floppy is needed.

Loader now uses C: even when there is a floppy in A:. To start a floppy, use `LOAD "A:"` then `LOAD "DISK"` from
+3 BASIC. To go back for good, use `LOAD "A:" ASN`. The +3e documentation says that holding CAPS SHIFT while switching
on ignores the permanent settings.

If you would rather leave Loader alone, skip this step and start the browser from +3 BASIC:

    LOAD "C:"
    LOAD "DISK"

## Adding games

### From a +3 floppy

Point C: at the partition you want the games in, copy them, then reboot. From +3 BASIC, with the games disk in A::

    MOVE "C:" OUT
    MOVE "C:" IN "Games"
    COPY "A:*.*" TO "C:"

- Put the name of your own partition in place of `Games`. To make a new one first, use e.g. `NEW DATA "Arcade",16`.
- `MOVE "C:" OUT` frees the letter. Without it you get `Drive already mapped` if C: is in use. If C: was not in use,
  leave that line out.
- For more floppies, change the disk and repeat the `COPY` line.
- `COPY` replaces files of the same name without asking. Many game disks have their own `DISK` file, which would replace
  the browser's, so copy those to a different partition from the one the browser is on.

**Then reboot:** reset the Spectrum, choose **Loader** and press ENTER to see the games in the +3e Browser. If they are
on another partition, move left or right to reach it. There is no `ASN` in these commands, so the change to C: is only
temporary: after the reboot C: is the browser's partition again.

### From a PC

PCs cannot read +3e partitions directly. The
[+3e file transfer page](https://worldofspectrum.org/zxplus3e/transfers.html) lists tools that can.

### Notes

- Snapshots must end in `.Z80` or `.SNA`, and must be on the card or hard disk. The +3e cannot load them from floppy.
- Programs copied from copy-protected floppies may not work from a partition.

## Using it

1. Move left and right to change drive, and up and down to choose a program.
2. Press fire, SPACE or ENTER to launch it.
3. To come back to the browser afterwards, reset the Spectrum and choose **Loader** again.

### Controls

| | Keys | Cursor keys | Joystick, port 1 or 2 |
|---|---|---|---|
| Move | Q / A | up / down | up / down |
| Change drive | O / P | left / right | left / right |
| Launch | SPACE or ENTER | | fire |

`D` drives (fire or `H` hides or shows one), `F` font size, `K` choose your own keys, `R` rescan, `X` exit to BASIC.
Keys, font size and hidden drives are saved in `BROWSER.CFG` on the drive the browser was started from.
Digits (used by the joysticks) and the command letters D E F H K N R X cannot be chosen as movement keys.

### Smaller font

Press `F` in the file list for a smaller font, which shows 32 programs at once, in two columns, instead of 16. Press it
again to go back. Up and down run through the first column and on into the second. The type column is left out, as
snapshots always end in `.Z80` or `.SNA`. The other screens keep the normal font.

![Small font](screenshots/small.png)

### Managing partitions

Press `D` for the drives screen, then:

- `N` creates a partition: type a name (up to 16 characters) and a size from 1 to 16MB. Just ENTER gives 16MB.
- `R` renames the selected partition. Its files and drive letter stay as they are.
- `E` deletes the selected partition.
- `F` formats it: all its files go, but its name, size and drive letter stay.

![Deleting](screenshots/delete.png)

**Deleting and formatting cannot be undone.** Both need a typed `Y`; any other key, or joystick fire, cancels.
CAPS SHIFT + SPACE cancels while typing. The partition the browser was started from is protected.
A brand new card must first be set up from +3 BASIC, see [Installing](#installing-on-an-sd-card-or-hard-disk).

## How it behaves

- The +3e documentation says only two partitions can be mounted at a time. The browser mounts what it can and
  swaps the others in when you select them. It never changes permanent drive letters.
- A program is recognised by its +3DOS header, not its name. CODE, arrays and text files are left out.
- Programs saved without `LINE` are RUN from their first line.
- The chosen program's drive becomes the default, so multi-part games find their other files.
- `.Z80` and `.SNA` files use the +3e's `SPECTRUM` command, which only loads from a card or hard disk, not from floppies.
- Limits: 64 drives, 512 files a drive, 29 remembered hidden drives.

## Building and testing

    python3 build.py
    gcc -O2 -o tests/bench tests/bench.c tests/z80.c
    python3 tests/run_tests.py

The tests need Pillow, the +3 v4.1 ROMs (`PLUS3_ROMS=path/prefix-`) and, in `roms/`, the `mmcen3e*`, `dvmen3e*`, `diven3e*`,
`sm8en3e*`, `zxcen3e*` and `zxaen3e*` files from [p3eroms.zip](https://worldofspectrum.org/zxplus3e/p3eroms.html).
The ROMs are not part of this project.

- `[+3e ROM ...]`: the genuine +3e v1.43 ROMs with emulated SD cards (`mmc` ZXMMC, `dvm` DivMMC) and ATA disks
  (`div` divIDE, `sm8` simple 8-bit, `zxc` ZXCF with one card or ZXCF+ with two, `zxa` ZXATASP),
  which those ROMs formatted, partitioned and filled themselves. Covers mounting, launching, 48K and 128K snapshots,
  and running from the card or disk with no floppy. Partitions made or deleted by the browser must match the ROM's own `NEW DATA`, `MOVE ... BIN` and `MOVE ... FOR` byte for byte. Add e.g.
  `--iface=div` to test just one interface.
- `[model]`: the +3 v4.1 ROMs with a model of the SD card calls, for awkward cases such as 20 partitions.
- The rest run the +3 v4.1 ROMs from an emulated floppy.

## Licence

[GPL-3.0](LICENSE). The +3e ROMs are not included and have their own terms.
