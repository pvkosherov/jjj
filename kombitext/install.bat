@echo off
rem kombitext: upload to the head unit over ENET.  Usage: install.bat [IP]   (default 169.254.199.99)
rem Password: the temporary root password from Bavarian SSH Client (asked 4 times).
set IP=%1
if "%IP%"=="" set IP=169.254.199.99
set SSH=ssh -o HostKeyAlgorithms=+ssh-rsa -o MACs=+hmac-sha1 root@%IP%
rem the folder on hu-omap; from hu-jacinto it is reached over Qnet
set T=T=/var/opt/hmi/data/rw/kombitext; case $(uname -n) in hu-jacinto*) T=/net/hu-omap$T;; esac;
echo [1/4] folder...
%SSH% "%T% mkdir -p $T && echo $T" || goto err
echo [2/4] libkombitext.so...
%SSH% "%T% cat > $T/libkombitext.so" < "%~dp0libkombitext.so" || goto err
echo [3/4] kombitext.sh...
%SSH% "%T% cat > $T/kombitext.sh" < "%~dp0kombitext.sh" || goto err
echo [4/4] install + KOMBI check...
%SSH% "%T% sh $T/kombitext.sh install" || goto err
echo.
echo OK. "kombi=1" above = the cluster answers.
pause
exit /b 0
:err
echo.
echo ERROR - see the message above.
pause
exit /b 1
