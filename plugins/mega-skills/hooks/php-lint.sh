#!/bin/sh
# PostToolUse (Edit/Write / edit_file/write_file): phpcs по только что изменённому PHP-файлу.
# Нарушения возвращаются агенту, чтобы он исправил их до пуша, а не
# после падения CI. Молчит, если файл не PHP, в проекте нет phpcs или
# непонятно, по какому стандарту проверять.
# Поддерживает Claude Code и Google Antigravity.

input=$(cat)
is_antigravity=no
if echo "$input" | jq -e '.conversationId // .toolCall' >/dev/null 2>&1; then
    is_antigravity=yes
fi

file=$(echo "$input" | jq -r '.toolCall.args.Path // .tool_input.file_path // empty' 2>/dev/null)
case "$file" in *.php) ;; *) [ "$is_antigravity" = yes ] && echo "{}"; exit 0 ;; esac
[ -f "$file" ] || { [ "$is_antigravity" = yes ] && echo "{}"; exit 0; }
command -v php >/dev/null 2>&1 || { [ "$is_antigravity" = yes ] && echo "{}"; exit 0; }

dir=$(dirname "$file")
root=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || { [ "$is_antigravity" = yes ] && echo "{}"; exit 0; }

# Ближайший vendor/bin/phpcs от файла вверх до корня репозитория.
phpcs=""
d="$dir"
while :; do
    if [ -x "$d/vendor/bin/phpcs" ]; then phpcs="$d/vendor/bin/phpcs"; break; fi
    [ "$d" = "$root" ] || [ "$d" = "/" ] && break
    d=$(dirname "$d")
done
[ -n "$phpcs" ] || { [ "$is_antigravity" = yes ] && echo "{}"; exit 0; }

# Стандарт: App/Standards/Laravel.xml (CRM_AGENT), иначе конфиг проекта.
base=$(dirname "$(dirname "$(dirname "$phpcs")")")
if [ -f "$base/Standards/Laravel.xml" ]; then
    standard="--standard=$base/Standards/Laravel.xml"
else
    standard=""
    for c in phpcs.xml phpcs.xml.dist .phpcs.xml .phpcs.xml.dist; do
        [ -f "$base/$c" ] && standard="--standard=$base/$c" && break
    done
    [ -n "$standard" ] || { [ "$is_antigravity" = yes ] && echo "{}"; exit 0; }
fi

# -n: только ошибки, без предупреждений — их в старых файлах много.
# shellcheck disable=SC2086
out=$("$phpcs" -q -n --report=emacs $standard "$file" 2>&1) && { [ "$is_antigravity" = yes ] && echo "{}"; exit 0; }
[ -n "$out" ] || { [ "$is_antigravity" = yes ] && echo "{}"; exit 0; }

# Оставить только ошибки в строках, изменённых относительно HEAD: старые
# ошибки файла агенту не исправлять, а шум мешает увидеть свои.
# Новый (неотслеживаемый) файл — проверяется целиком.
if git -C "$root" ls-files --error-unmatch "$file" >/dev/null 2>&1; then
    ranges=$(git -C "$root" diff -U0 HEAD -- "$file" 2>/dev/null \
        | sed -n 's/^@@ -[0-9,]* +\([0-9]*\)\(,\([0-9]*\)\)\{0,1\} @@.*/\1 \3/p' | tr '\n' ';')
    # Диапазоны через «;»: BSD awk не принимает перевод строки в -v.
    out=$(echo "$out" | awk -v ranges="$ranges" '
        BEGIN {
            n = split(ranges, r, ";")
            for (i = 1; i <= n; i++) {
                split(r[i], p, " ")
                if (p[1] == "") continue
                cnt = (p[2] == "") ? 1 : p[2]
                if (cnt > 0) { s[++k] = p[1]; e[k] = p[1] + cnt - 1 }
            }
        }
        match($0, /:[0-9]+:[0-9]+: /) {
            line = substr($0, RSTART + 1) + 0
            for (i = 1; i <= k; i++) if (line >= s[i] && line <= e[i]) { print; next }
        }')
    [ -n "$out" ] || { [ "$is_antigravity" = yes ] && echo "{}"; exit 0; }
fi

{
    echo "phpcs нашёл ошибки стиля в изменённых строках $file:"
    echo "$out" | head -30
    echo "Исправь их. phpcbf ($(dirname "$phpcs")/phpcbf $standard \"$file\") правит весь файл, включая старый код, — запускать его, только если это не раздует диф."
} >&2

if [ "$is_antigravity" = yes ]; then
    echo "{}"
fi
exit 2
