@echo off
rem kombitext: upload to the head unit over ENET.  Usage: install.bat [IP]   (default 169.254.199.99)
rem Password: the temporary root password from Bavarian SSH Client (asked 5 times).
set IP=%1
if "%IP%"=="" set IP=169.254.199.99
set SSH=ssh -o HostKeyAlgorithms=+ssh-rsa -o MACs=+hmac-sha1 root@%IP%
rem everything runs on hu-omap: from hu-jacinto through "on -f hu-omap" (as the CarPlay Advanced installer does)
set O=O=; case $(uname -n) in hu-jacinto*) O='on -f hu-omap';; esac;
set D=/var/opt/hmi/data/rw/kombitext
echo [1/5] folder...
%SSH% "%O% $O /bin/ksh -c 'mkdir -p %D% && uname -n'" || goto err
echo [2/5] libkombitext.so...
%SSH% "%O% $O /bin/ksh -c 'cat > %D%/libkombitext.so'" < "%~dp0libkombitext.so" || goto err
echo [3/5] kombitext.sh...
%SSH% "%O% $O /bin/ksh -c 'cat > %D%/kombitext.sh'" < "%~dp0kombitext.sh" || goto err
echo [4/5] boot.sh...
%SSH% "%O% $O /bin/ksh -c 'cat > %D%/boot.sh'" < "%~dp0boot.sh" || goto err
echo [5/5] install + KOMBI check...
%SSH% "%O% $O /bin/sh %D%/kombitext.sh install" || goto err
echo.
echo OK. "kombi=1" above = the cluster answers.
pause
exit /b 0
:err
echo.
echo ERROR - see the message above.
pause
exit /b 1
