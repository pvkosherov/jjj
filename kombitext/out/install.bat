@echo off
rem kombitext: upload to the head unit over ENET.  Usage: install.bat [IP]   (default 169.254.199.99)
rem Password: the temporary root password from Bavarian SSH Client (asked 5 times).
set IP=%1
if "%IP%"=="" set IP=169.254.199.99
set SSH=ssh -o HostKeyAlgorithms=+ssh-rsa -o MACs=+hmac-sha1 root@%IP%
rem a running library cannot be overwritten (Resource busy): it goes up as .new and replaces the old one with mv
rem everything runs on hu-omap: from hu-jacinto through "on -f hu-omap" (as the CarPlay Advanced installer does)
set O=O=; case $(uname -n) in hu-jacinto*) O='on -f hu-omap';; esac;
set D=/var/opt/hmi/data/rw/kombitext
echo [1/5] folder + text files...
%SSH% "%O% $O /bin/ksh -c 'mkdir -p %D% && cat > %D%/kombitext-files.sh'" < "%~dp0kombitext-files.sh" || goto err
echo [2/5] libkombitext.so...
%SSH% "%O% $O /bin/ksh -c 'cat > %D%/libkombitext.so.new && mv -f %D%/libkombitext.so.new %D%/libkombitext.so'" < "%~dp0libkombitext.so" || goto err
echo [3/5] libKombiText.so (menu)...
%SSH% "%O% $O /bin/ksh -c 'cat > %D%/libKombiText.so.new && mv -f %D%/libKombiText.so.new %D%/libKombiText.so'" < "%~dp0libKombiText.so" || goto err
echo [4/5] KombiText_ALL_Texts.zip (menu texts)...
%SSH% "%O% $O /bin/ksh -c 'cat > %D%/KombiText_ALL_Texts.zip'" < "%~dp0KombiText_ALL_Texts.zip" || goto err
echo [5/5] install + KOMBI check...
%SSH% "%O% $O /bin/ksh -c '/bin/sh %D%/kombitext-files.sh %D% && /bin/sh %D%/kombitext.sh install'" || goto err
echo.
echo OK. "kombi=1" above = the cluster answers.
pause
exit /b 0
:err
echo.
echo ERROR - see the message above.
pause
exit /b 1
