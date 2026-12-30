#!/bin/ksh
# kombitext boot.sh — автоматичен старт на "engine" при всяко пускане на мултимедията (kombitext.sh autostart on).
#
# Пуска се от един ред в /bin/start_screen.sh, на заден план, така че зареждането не го чака и не зависи от него.
# При зареждане /var още го няма (връзката я прави HMI-launcher-ът по-късно), затова флагът се чете от самия диск:
# /fs/sda1/opt/hmi/data/ID5/kombitext е същата папка като /var/opt/hmi/data/rw/kombitext.
#
# Пазач: докато има файл autostart, на всеки 30 s проверява дали engine работи и ако не, го пуска (след сън на колата, ако
# километражът или шлюзът още не отговарят и т.н.). Показателите са в autostart (напр. coolant,intake,volt).
# Менюто "Километраж" (файл menu, от kombitext.sh menu on): на всеки 2 s изпълнява командите, които менюто е записало в
# kombitext.cmd (HMI-то само не може да пуска kombitext.sh). "B47 Монитор" (файл mon): щом страница е на екрана
# (b47mon.want), пуска четенето за нея (kombitext.sh monitor), ако engine не чете и за нея. Пазачът върви, докато има autostart,
# menu или mon.
#   kombitext.sh stop           спира до следващото пускане на мултимедията (или до engine)
#   kombitext.sh autostart off  маха реда от start_screen.sh и файла autostart; пазачът спира до 30 s
DD=${KT_TEST_DD:-/fs/sda1/opt/hmi/data/ID5/kombitext}   # KT_TEST_*: само за тестовете
D=${KT_TEST_D:-/var/opt/hmi/data/rw/kombitext}
SHM=${KT_TEST_SHM:-/dev/shmem}
BLOG=$SHM/kombitext.boot.log
PAUSE=$SHM/kombitext.paused
PID=$SHM/kombitext.boot.pid
EVERY=${KT_TEST_EVERY:-30}
TICK=${KT_TEST_TICK:-2}
CMD=$D/kombitext.cmd
log() { echo "$(date +%H:%M:%S) $*" >> $BLOG; }

wanted() { [ -f $DD/autostart ] || [ -f $DD/menu ] || [ -f $DD/mon ]; }
wanted || exit 0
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
sh_() { ${KT_TEST_SH:-/bin/sh} $D/kombitext.sh "$@"; }
menu_cmds() {    # командите от менюто, по ред; само познатите думи
    [ -f $CMD ] || return 0
    mv -f $CMD $CMD.run 2> /dev/null || return 0
    while read -r c a b; do
        case "$a$b" in *[!a-z,]*) log "менюто: странна команда: $c $a $b"; continue ;; esac
        case "$c $a" in
            "engine "*|"restart "*|"stop "|"autostart on")
                log "менюто: $c $a $b"
                out=$(sh_ $c $a $b 2>&1 < /dev/null)
                log "  ${out##*$NL}" ;;
            *) log "менюто: непозната команда: $c $a $b" ;;
        esac
    done < $CMD.run
    rm -f $CMD.run
}
rm -f $CMD $CMD.run                          # стари натискания отпреди рестарта

fails=0
left=0
while wanted; do
    menu_cmds
    if [ -f $DD/mon ] && [ -f $SHM/b47mon.want ]; then
        mp=
        [ -f $SHM/b47mon.pid ] && read -r mp < $SHM/b47mon.pid
        case "$mp" in ''|*[!0-9]*) mp= ;; esac
        if ! { [ -n "$mp" ] && kill -0 "$mp" 2> /dev/null; } && ! sh_ running; then
            log "B47 Монитор: страница на екрана, пускам четенето"
            sh_ monitor > /dev/null 2>&1
        fi
    fi
    if [ $left -le 0 ]; then
        left=$EVERY
        if [ -f $DD/autostart ] && [ ! -f $PAUSE ] && ! sh_ running; then
            items=
            read -r items < $DD/autostart
            out=$(sh_ engine "${items:-coolant,intake,volt}" 2>&1)
            if sh_ running; then
                log "engine ${items:-coolant,intake,volt} пуснат"
                fails=0
            else
                fails=$((fails + 1))
                # в лога: първият неуспех и после всеки 20-и (около 10 минути), за да не расте
                case $fails in 1|*[02468]0) log "engine не тръгна (опит $fails): ${out##*$NL}" ;; esac
            fi
        fi
    fi
    sleep $TICK
    left=$((left - TICK))
done
log "няма autostart, меню и монитор: край"
rm -f $PID
exit 0
