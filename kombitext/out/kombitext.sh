#!/bin/sh
# kombitext.sh — свой текст в километража на BMW G-серия с NBT Evo (iDrive 6). Пуска се на мултимедията през SSH.
#
#   sh kombitext.sh install            (от папката, в която са качени файловете) копира в /var/opt/hmi/data/rw/kombitext
#   sh /var/opt/hmi/data/rw/kombitext/kombitext.sh <команда>
#     probe                            отговаря ли километражът (нищо не се праща)
#     show "ТЕКСТ" [секунди] [число]   показва текста (по подразбиране 20 s) и после го маха
#     start ["ТЕКСТ"] [число]          показва на заден план, докато не дадеш stop; текстът се сменя с set
#     set "ТЕКСТ" [число]              сменя текста, докато работи start
#     stop                             спира start и маха текста
#     demo                             няколко съобщения едно след друго (~25 s)
#     engine [oil,coolant]             данни от двигателя на живо (по ред), докато не дадеш stop
#                                      показатели: oil, coolant, intake, volt, boost
#     obd 05                           една OBD заявка 01 05 към двигателя: суров отговор (за проверка)
#     clear                            маха каквото е останало в километража
#     log                              последните съобщения на start
#     uninstall                        спира и изтрива всичко
D=/var/opt/hmi/data/rw/kombitext
LIB=$D/libkombitext.so
FILE=/dev/shmem/kombitext.txt
RUN=/dev/shmem/kombitext.engine
LOG=/dev/shmem/kombitext.log

if [ "$1" = install ]; then
    SRC=${0%/*}
    [ "$SRC" = "$0" ] && SRC=.
    case "$(uname -n)" in
        hu-jacinto*) T=/net/hu-omap$D ;;
        *) T=$D ;;
    esac
    mkdir -p "$T" || { echo "Не мога да създам $T"; exit 1; }
    [ "$(cd "$SRC" && pwd)" = "$(cd "$T" && pwd)" ] && SAME=1 || SAME=
    for f in libkombitext.so kombitext.sh; do
        [ -n "$SAME" ] && continue
        cp "$SRC/$f" "$T/$f" || { echo "Не мога да копирам $f"; exit 1; }
        a=$(ls -l "$SRC/$f" | awk '{print $5}'); b=$(ls -l "$T/$f" | awk '{print $5}')
        [ "$a" = "$b" ] || { echo "Размерът на $f не съвпада ($a / $b)"; exit 1; }
    done
    chmod 755 "$T/libkombitext.so" "$T/kombitext.sh"
    ls -l "$T"    # размери: libkombitext.so трябва да е като в SHA256SUMS / в zip-а
    echo "Инсталирано в $D"
    case "$(uname -n)" in
        hu-jacinto*) exec on -f hu-omap /bin/sh "$D/kombitext.sh" probe ;;
        *) exec /bin/sh "$D/kombitext.sh" probe ;;
    esac
fi

# всичко останало върви на hu-omap (там е HMI и оттам се стига до километража)
case "$(uname -n)" in
    hu-jacinto*) exec on -f hu-omap /bin/sh "$D/kombitext.sh" "$@" ;;
esac
[ -f "$LIB" ] || { echo "Няма $LIB: първо install"; exit 1; }

write_file() {    # write_file ТЕКСТ [ЧИСЛО]
    printf '%s\n%s\n' "$1" "${2:-0}" > "$FILE"
}
is_running() {    # флагът е там и логът не казва, че е спряло (без grep \|: QNX grep не го поддържа)
    [ -f "$FILE" ] || [ -f "$RUN" ] || return 1
    case "$(cat "$LOG" 2>/dev/null)" in
        *край*|*"НЕ успя"*|*"няма връзка"*|*"не прие"*|*"KT_"*) rm -f "$FILE" "$RUN"; return 1 ;;
    esac
    return 0
}

case "$1" in
    probe)
        KT_MODE=probe LD_PRELOAD=$LIB /bin/cat ;;
    show)
        [ -n "$2" ] || { echo 'Употреба: show "ТЕКСТ" [секунди] [число]'; exit 1; }
        KT_MODE=show KT_TEXT="$2" KT_SECONDS="${3:-20}" KT_DIST="${4:-0}" LD_PRELOAD=$LIB /bin/cat ;;
    start)
        if is_running; then echo "Вече работи; смени текста с set или спри със stop"; exit 1; fi
        write_file "${2:-kombitext}" "$3"
        ( trap '' HUP; KT_MODE=show KT_FILE=$FILE KT_SECONDS=0 LD_PRELOAD=$LIB /bin/cat < /dev/null > "$LOG" 2>&1 & )
        sleep 2
        cat "$LOG" ;;
    set)
        [ -n "$2" ] || { echo 'Употреба: set "ТЕКСТ" [число]'; exit 1; }
        [ -f "$FILE" ] || { echo "Не работи: първо start"; exit 1; }
        write_file "$2" "$3" ;;
    engine)
        if is_running; then echo "Вече работи; спри със stop"; exit 1; fi
        echo 1 > "$RUN"
        ( trap '' HUP; KT_MODE=engine KT_FILE=$RUN KT_ITEMS="${2:-oil,coolant}" LD_PRELOAD=$LIB /bin/cat < /dev/null > "$LOG" 2>&1 & )
        sleep 4
        cat "$LOG" ;;
    obd)
        KT_MODE=obd KT_PID="${2:-05}" LD_PRELOAD=$LIB /bin/cat ;;
    stop)
        rm -f "$FILE" "$RUN"
        sleep 3
        cat "$LOG" 2>/dev/null ;;
    demo)
        sh "$D/kombitext.sh" start "Здравей!" 1 || exit 1
        sleep 5; write_file "BMW G31 520d" 2
        sleep 5; write_file "Час $(date +%H:%M)" 3
        sleep 5; write_file "kombitext работи" 4
        sleep 5; sh "$D/kombitext.sh" stop ;;
    clear)
        rm -f "$FILE" "$RUN"
        sleep 2
        KT_MODE=clear LD_PRELOAD=$LIB /bin/cat ;;
    log)
        cat "$LOG" 2>/dev/null || echo "Няма лог" ;;
    uninstall)
        rm -f "$FILE" "$RUN"; sleep 3
        rm -rf "$D" "$LOG"
        echo "Изтрито" ;;
    *)
        sed -n '2,19p' "$0" ;;
esac
