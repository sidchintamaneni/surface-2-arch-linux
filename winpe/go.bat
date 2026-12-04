@echo off
echo.
echo ================================================================
echo  Arch Linux installer for Surface 2
echo  This ERASES the Surface's internal storage (disk 0) and writes
echo  Arch Linux to it: ALL your files and settings are lost.
echo.
echo  Only want to fix a tablet that won't boot? Type  fix  instead.
echo ================================================================
echo.
set ANSWER=
set /p ANSWER=Type ERASE (in capitals) to wipe and reinstall, anything else cancels: 
if not "%ANSWER%"=="ERASE" (echo Cancelled. Nothing was changed.& goto :eof)
diskpart /s diskpart.scr
for %%D in (C D E F G H I J K L M N O P Q R S T U V W X Y Z) do (
  if exist %%D:\arch-emmc.img (
    echo Writing from %%D:\arch-emmc.img ...
    %BinDir%\wdd\wdd.exe if=%%D:\arch-emmc.img of=\\.\PHYSICALDRIVE0 bs=4096 progress
    goto done
  )
)
echo ERROR: arch-emmc.img not found on any drive.
goto end
:done
echo.
echo ================================================================
echo  DONE. Unplug the USB stick, then type:  exit
echo ================================================================
:end
