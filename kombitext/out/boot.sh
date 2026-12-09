#!/bin/ksh
# kombitext boot.sh — автоматичен старт на "engine" при всяко пускане на мултимедията (kombitext.sh autostart on).
#
# Пуска се от един ред в /bin/start_screen.sh, на заден план, така че зареждането не го чака и не зависи от него.
# При зареждане /var още го няма (връзката я прави HMI-launcher-ът по-късно), затова флагът се чете от самия диск:
# /fs/sda1/opt/hmi/data/ID5/kombitext е същата папка като /var/opt/hmi/data/rw/kombitext.
#
# Пазач: докато има файл autostart, на всеки 30 s проверява дали engine работи и ако не, го пуска (след сън на колата, ако
# километражът или шлюзът още не отговарят и т.н.). Показателите са в autostart (напр. coolant,intake,volt).
#   kombitext.sh stop           спира до следващото пускане на мултимедията (или до engine)
#   kombitext.sh autostart off  маха реда от start_screen.sh и файла autostart; пазачът спира до 30 s
DD=${KT_TEST_DD:-/fs/sda1/opt/hmi/data/ID5/kombitext}   # KT_TEST_*: само за тестовете
D=${KT_TEST_D:-/var/opt/hmi/data/rw/kombitext}
SHM=${KT_TEST_SHM:-/dev/shmem}
BLOG=$SHM/kombitext.boot.log
PAUSE=$SHM/kombitext.paused
PID=$SHM/kombitext.boot.pid
EVERY=${KT_TEST_EVERY:-30}
log() { echo "$(date +%H:%M:%S) $*" >> $BLOG; }

[ -f $DD/autostart ] || exit 0
if [ -f $PID ]; then                          # един пазач стига
    old=
    read -r old < $PID
    case "$old" in ''|*[!0-9]*) ;; *) kill -0 "$old" 2> /dev/null && exit 0 ;; esac
fi
echo $$ > $PID
[ -n "$KT_BOOT_KEEP_PAUSE" ] || rm -f $PAUSE
log "старт"
i=0
while [ ! -f $D/kombitext.sh ]; do          # /var идва с HMI
    i=$((i + 1))
    if [ $i -gt 120 ]; then log "$D не се появи за 10 минути: спирам"; rm -f $PID; exit 0; fi
    sleep 5
done
sleep ${KT_BOOT_DELAY:-20}                   # километражът и HMI да са готови

NL='
'
fails=0
while [ -f $DD/autostart ]; do
    if [ ! -f $PAUSE ] && ! ${KT_TEST_SH:-/bin/sh} $D/kombitext.sh running; then
        items=
        read -r items < $DD/autostart
        out=$(${KT_TEST_SH:-/bin/sh} $D/kombitext.sh engine "${items:-coolant,intake,volt}" 2>&1)
        if ${KT_TEST_SH:-/bin/sh} $D/kombitext.sh running; then
            log "engine ${items:-coolant,intake,volt} пуснат"
            fails=0
        else
            fails=$((fails + 1))
            # в лога: първият неуспех и после всеки 20-и (около 10 минути), за да не расте
            case $fails in 1|*[02468]0) log "engine не тръгна (опит $fails): ${out##*$NL}" ;; esac
        fi
    fi
    sleep $EVERY
done
log "autostart е изключен: край"
rm -f $PID
exit 0
