@echo off
rem Repair booting on the Surface 2 WITHOUT erasing anything:
rem puts the original Open-RT kernel and boot menu back on the EFI partition.
echo.
echo  Restoring the original kernel and boot configuration.
echo  Your files and settings on the internal storage are NOT touched.
echo.
(echo sel dis 0& echo sel par 1& echo assign letter=S) > X:\fix-diskpart.txt
diskpart /s X:\fix-diskpart.txt >nul
if not exist S:\test.efi (echo  Could not find the Linux EFI partition on disk 0. Nothing changed.& goto :eof)
if exist S:\boot-5.17.efi copy /y S:\boot-5.17.efi S:\boot.efi >nul && echo  - kernel: restored boot-5.17.efi
if exist S:\efi\microsoft\boot\bcd.orig copy /y S:\efi\microsoft\boot\bcd.orig S:\efi\microsoft\boot\bcd >nul && echo  - boot menu: restored original
del /q S:\efi\microsoft\boot\bcd.LOG* 2>nul
echo.
echo  DONE. Unplug the USB stick, then type: exit
