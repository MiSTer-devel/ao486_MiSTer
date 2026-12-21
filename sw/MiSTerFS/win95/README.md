# MFSLFN.VXD: long file names for the MiSTerFS drive in Windows 95

`MISTERFS.EXE` gives DOS a drive whose files are in the shared folder of the MiSTer.
It is a DOS driver, so it only knows 8.3 names. Windows 95 goes through it, and the
Explorer shows `LETTER~1.TXT` where the SD card has `Letter to my sister.txt`.

`MFSLFN.VXD` is a network file system driver for Windows 95. When Windows starts, it
takes the drive over from `MISTERFS.EXE` and asks the MiSTer for the long names itself.
When Windows ends, the drive goes back to `MISTERFS.EXE`.

## What it needs

- A MiSTer program that knows the requests for long names (`support/x86/x86_share.cpp`
  in Main_MiSTer). With an older one the driver does nothing, and the drive works as before.
- `MISTERFS.EXE` in AUTOEXEC.BAT, as usual, for DOS. The driver uses the same drive
  letter. Without `MISTERFS.EXE` it takes the first free letter from E:.

## Installing it

In Windows, right-click `MFSLFN.INF`, choose Install, and restart.
To remove it: Control Panel, Add/Remove Programs, MiSTerFS long file names.

By hand: copy `MFSLFN.VXD` to `C:\WINDOWS\SYSTEM`, add the line `device=mfslfn.vxd` to the
`[386Enh]` part of `C:\WINDOWS\SYSTEM.INI`, and restart. To remove it, take the line away.

If Windows does not start any more, choose the command prompt of the start menu (F8) and
delete `C:\WINDOWS\SYSTEM\MFSLFN.VXD`. Windows then says at each start that the file is missing,
until the driver is removed in the Control Panel.

## Limits

- Names can have 255 characters and paths 260, as on a disk of Windows 95. A name that
  Windows could not write in its own code page, or with a character it does not allow,
  shows up as its 8.3 alias.
- The SD card has no place for the attributes of DOS (read-only, hidden, system): setting
  them does nothing, as with `MISTERFS.EXE`. Files only have the date of their last change.
- Two programs can open the same file at the same time, whatever sharing mode they ask
  for, and locks on parts of a file are accepted without doing anything.
- Windows shows at most 2 GB for the size of the drive, whatever the size of the card.

## Building it

`sh build.sh`, on Linux. It needs gcc and ld with 32-bit x86 output, and Python 3. No
Microsoft tool or header is used: `mkvxd.py` turns the linked file into a VxD, and `ifs.h`
describes the few parts of the Windows 95 DDK that the driver uses.

## Licence

MIT, like the rest of `sw/MiSTerFS`.
