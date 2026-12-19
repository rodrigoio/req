#!/usr/bin/env bash
# Tests for lib/core.sh and lib/ui.sh.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$ROOT/tests/helpers.sh"
source "$ROOT/lib/core.sh"
source "$ROOT/lib/ui.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

test_missing_deps() {
    echo "core: dependencies"
    local out
    out=$(REQ_REQUIRED_CMDS=(bash req_cmd_missing_xyz); req_missing_deps)
    assert_eq "req_cmd_missing_xyz" "$out" "lists only the missing dependency"
    out=$(REQ_REQUIRED_CMDS=(bash); req_missing_deps)
    assert_eq "" "$out" "nothing missing when everything exists"
}

test_check_deps_message() {
    local out status
    out=$(REQ_REQUIRED_CMDS=(req_cmd_missing_xyz); req_check_deps 2>&1)
    status=$?
    assert_eq "1" "$status" "check_deps fails with a missing dependency"
    assert_contains "req: error: missing dependencies: req_cmd_missing_xyz" "$out" "message names the dependency"
    assert_eq "req: error: missing dependencies: req_cmd_missing_xyz" "$out" "message is a single line naming the package"
    out=$(REQ_REQUIRED_CMDS=(req_cmd_missing_xyz curl_missing_abc); req_check_deps 2>&1)
    assert_contains "req_cmd_missing_xyz curl_missing_abc" "$out" "lists every missing package on the same line"
    assert_not_contains "sudo" "$out" "message has no sudo"
    assert_not_contains "install" "$out" "message has no install command"
    REQ_COLORS=1
    out=$(REQ_REQUIRED_CMDS=(req_cmd_missing_xyz); req_check_deps 2>&1)
    REQ_COLORS=0
    assert_contains $'\033[38;5;208mreq_cmd_missing_xyz\033[0m' "$out" "package names are orange"
}

# fake_editor <path> <sh commands> - writes an executable "editor" script.
fake_editor() { printf '#!/bin/sh\n%s\n' "$2" >"$1"; chmod +x "$1"; }

test_editor() {
    echo "core: external editor"
    local bin=$TMP/edbin out status
    mkdir -p "$bin"
    assert_eq "myvisual" "$(VISUAL=myvisual EDITOR=myeditor req_editor)" "VISUAL comes first"
    assert_eq "myeditor" "$(VISUAL='' EDITOR=myeditor req_editor)" "then EDITOR"
    assert_eq "code -w" "$(VISUAL="code -w" req_editor)" "arguments are kept"
    printf '#!/bin/sh\n' >"$bin/vi"; chmod +x "$bin/vi"
    assert_eq "vi" "$(VISUAL='' EDITOR='' PATH=$bin req_editor)" "then vi when there is no vim"
    printf '#!/bin/sh\n' >"$bin/vim"; chmod +x "$bin/vim"
    assert_eq "vim" "$(VISUAL='' EDITOR='' PATH=$bin req_editor)" "vim wins over vi"
    mkdir -p "$TMP/empty"
    VISUAL='' EDITOR='' PATH=$TMP/empty req_editor >/dev/null; assert_eq "1" "$?" "fails when there is no editor"

    # A fake editor that appends a line, as a user would type.
    # shellcheck disable=SC2016  # the script text is meant to be expanded by sh, not here
    fake_editor "$bin/appender" 'echo more >>"$1"'
    VISUAL=$bin/appender req_edit_text $'first\nsecond' .json; status=$?
    assert_eq "0" "$status" "an edit succeeds"
    assert_eq $'first\nsecond\nmore' "$REQ_EDIT_TEXT" "the edited text comes back without trailing breaks"
    fake_editor "$bin/spy" "printf '%s' \"\${1##*/}\" >'$TMP/name'; cat \"\$1\" >'$TMP/seen'"
    mkdir -p "$TMP/ed-tmp"
    TMPDIR=$TMP/ed-tmp VISUAL="$bin/spy" req_edit_text '{"a":1}' .json
    assert_eq "raw_data.json" "$(<"$TMP/name")" "the temporary file carries the suffix"
    assert_eq '{"a":1}' "$(<"$TMP/seen")" "the editor sees the initial text"
    assert_eq "0" "$(find "$TMP/ed-tmp" -mindepth 1 | wc -l)" "the temporary files are removed"
    VISUAL="env REQ_X=1 $bin/spy" req_edit_text 'x'
    assert_eq "0" "$?" "an editor command with arguments works"
    VISUAL="$bin/spy" req_edit_text ''
    assert_eq "" "$REQ_EDIT_TEXT" "an emptied text comes back empty"

    # shellcheck disable=SC2016  # idem
    fake_editor "$bin/failer" 'echo changed >"$1"; exit 3'
    VISUAL=$bin/failer req_edit_text 'keep'; status=$?
    assert_eq "1" "$status" "an editor that fails is reported"
    assert_eq "keep" "$REQ_EDIT_TEXT" "and the original text is kept"
    VISUAL='' EDITOR='' PATH=$TMP/empty req_edit_text 'x'; assert_eq "2" "$?" "no editor gives status 2"
}

test_editor_for_a_file() {
    echo "core: external editor on a file"
    local bin=$TMP/filebin file=$TMP/edited-file-test status
    mkdir -p "$bin" "$TMP/empty-file-bin"
    ln -s "$(command -v sh)" "$bin/sh"      # the only tool the editor run needs, so the PATH can hold just the fakes
    printf '#!/bin/sh\n' >"$bin/vi"; chmod +x "$bin/vi"
    assert_eq "vi" "$(VISUAL='' EDITOR='' PATH=$bin req_editor)" "with no candidates the fallbacks are still vim, then vi"
    assert_eq "" "$(VISUAL='' EDITOR='' PATH=$bin req_editor vim nano)" "vi is not a candidate when the caller names vim and nano"
    printf '#!/bin/sh\n' >"$bin/nano"; chmod +x "$bin/nano"
    assert_eq "nano" "$(VISUAL='' EDITOR='' PATH=$bin req_editor vim nano)" "nano is used when there is no vim"
    printf '#!/bin/sh\n' >"$bin/vim"; chmod +x "$bin/vim"
    assert_eq "vim" "$(VISUAL='' EDITOR='' PATH=$bin req_editor vim nano)" "vim wins over nano"
    assert_eq "myvisual" "$(VISUAL=myvisual EDITOR=myeditor PATH=$bin req_editor vim nano)" "the user's VISUAL still comes first"
    assert_eq "myeditor" "$(VISUAL='' EDITOR=myeditor PATH=$bin req_editor vim nano)" "then EDITOR, before vim and nano"
    VISUAL='' EDITOR='' PATH=$TMP/empty-file-bin req_editor vim nano >/dev/null
    assert_eq "1" "$?" "fails when none of the candidates exists"

    # A fake editor that appends a line to the file it is given, as a user would type.
    # shellcheck disable=SC2016  # the script text is meant to be expanded by sh, not here
    fake_editor "$bin/vim" 'echo "written-by-vim" >>"$1"'
    printf 'first=1\n' >"$file"
    VISUAL='' EDITOR='' PATH=$bin req_edit_file "$file" vim nano; status=$?
    assert_eq "0" "$status" "an edit succeeds"
    assert_eq $'first=1\nwritten-by-vim' "$(<"$file")" "the editor works on the file itself, not on a copy"
    # shellcheck disable=SC2016  # idem
    fake_editor "$bin/nano" 'echo "written-by-nano" >>"$1"'
    rm -f "$bin/vim"
    VISUAL='' EDITOR='' PATH=$bin req_edit_file "$file" vim nano
    assert_contains "written-by-nano" "$(<"$file")" "nano runs when vim is not there"
    # shellcheck disable=SC2016  # idem
    fake_editor "$bin/failer" 'echo changed >"$1"; exit 3'
    VISUAL=$bin/failer req_edit_file "$file" vim nano; status=$?
    assert_eq "1" "$status" "an editor that fails is reported"
    VISUAL="env REQ_X=1 $bin/nano" req_edit_file "$file" vim nano
    assert_eq "0" "$?" "an editor command with arguments works"
    rm -f "$bin/nano" "$bin/vi"
    VISUAL='' EDITOR='' PATH=$TMP/empty-file-bin req_edit_file "$file" vim nano; status=$?
    assert_eq "2" "$status" "no editor gives status 2"
}

test_bash_check() {
    local out status
    out=$(REQ_REQUIRED_BASH_MAJOR=99 req_check_bash 2>&1)
    status=$?
    assert_eq "1" "$status" "check_bash fails with an old version"
    assert_contains "bash 99+" "$out" "message names the required version"
    req_check_bash
    assert_eq "0" "$?" "current bash meets the minimum"
}

# fake_tool <dir> <name> <first line of --version> - an executable that answers --version with one line.
fake_tool() {
    mkdir -p "$1"
    printf '#!/bin/sh\necho "%s"\n' "$3" >"$1/$2"
    chmod +x "$1/$2"
}

test_versions() {
    echo "core: versions of the dependencies"
    assert_eq "1.6" "$(req_version_number "jq-1.6-159-gcff5336")" "jq with a git suffix: 1.6"
    assert_eq "1.7.1" "$(req_version_number "jq-1.7.1")" "jq with three parts"
    assert_eq "7.61.1" "$(req_version_number "curl 7.61.1 (x86_64-redhat-linux-gnu) libcurl/7.61.1")" "the first number of the curl line"
    assert_eq "5.2.15" "$(req_version_number "5.2.15(1)-release")" "the bash version"
    req_version_number "no number here" >/dev/null
    assert_eq "1" "$?" "a text with no number: status 1"
    req_version_ge 5.2.15 4.4; assert_eq "0" "$?" "5.2.15 is newer than 4.4"
    req_version_ge 4.4 4.4; assert_eq "0" "$?" "the minimum itself is enough"
    req_version_ge 4.4.20 4.4; assert_eq "0" "$?" "4.4.20 meets 4.4"
    req_version_ge 7.61 7.61.0; assert_eq "0" "$?" "a missing part counts as 0"
    req_version_ge 4.3 4.4; assert_eq "1" "$?" "4.3 is older than 4.4"
    req_version_ge 7.60.9 7.61.0; assert_eq "1" "$?" "7.60.9 is older than 7.61.0"
    req_version_ge 1.10 1.9; assert_eq "0" "$?" "1.10 is newer than 1.9, as numbers"
    req_version_ge 1.5 1.6; assert_eq "1" "$?" "jq 1.5 is older than 1.6"
    req_version_ge 2 1.6; assert_eq "0" "$?" "a version with one part: 2 is newer than 1.6"
    req_version_ge 1.06 1.6; assert_eq "0" "$?" "a part with a leading zero is a number, not octal"
    local bin=$TMP/vbin
    fake_tool "$bin" curl "curl 7.61.1 (x86_64-redhat-linux-gnu) libcurl/7.61.1 OpenSSL/1.1.1k"
    fake_tool "$bin" jq "jq-1.6"
    assert_eq "7.61.1" "$(PATH=$bin req_dep_version curl)" "the version of curl, from its first line"
    assert_eq "1.6" "$(PATH=$bin req_dep_version jq)" "the version of jq"
    assert_eq "${BASH_VERSION%%[!0-9.]*}" "$(req_dep_version bash)" "the version of bash is the running one"
    PATH=$TMP/empty-version-bin req_dep_version curl >/dev/null 2>&1
    assert_eq "1" "$?" "a dependency that is not there has no version"
    req_dep_version perl >/dev/null
    assert_eq "1" "$?" "a name that is not a dependency of req has none"
    local d ok=0
    for d in bash curl jq; do
        [[ -n ${REQ_MIN_VERSION[$d]-} ]] && ok=$((ok + 1))
    done
    assert_eq "3" "$ok" "the table has a minimum for bash, curl and jq"
}

test_check_versions() {
    echo "core: the version lock"
    local bin=$TMP/lockbin out status real_path=$PATH
    out=$(req_check_versions 2>&1); status=$?
    assert_eq "0" "$status" "the dependencies of this machine meet the minimums"
    fake_tool "$bin" curl "curl 7.29.0 (x86_64-redhat-linux-gnu) libcurl/7.29.0"
    fake_tool "$bin" jq "jq-1.5"
    out=$(PATH=$bin:$real_path req_check_versions 2>&1); status=$?
    assert_eq "1" "$status" "an old curl and an old jq stop req"
    assert_contains "req: error: incompatible dependencies" "$out" "the message says what happened"
    assert_contains "curl: found 7.29.0, ${REQ_MIN_VERSION[curl]} or newer is required" "$out" "it names curl, its version and the required one"
    assert_contains "jq: found 1.5, ${REQ_MIN_VERSION[jq]} or newer is required" "$out" "it names jq too, all in one message"
    assert_not_contains "bash:" "$out" "bash meets the minimum and is not listed"
    assert_not_contains "install" "$out" "no install command"
    out=$(REQ_MIN_VERSION=([bash]=99.0 [curl]=7.0 [jq]=1.0); req_check_versions 2>&1)
    assert_contains "bash: found ${BASH_VERSION%%[!0-9.]*}, 99.0 or newer is required" "$out" "bash is checked too"
    REQ_COLORS=1
    out=$(PATH=$bin:$real_path req_check_versions 2>&1)
    REQ_COLORS=0
    assert_contains $'\033[38;5;208mjq\033[0m: found 1.5' "$out" "the names are orange"
    fake_tool "$bin" jq "something with no number"
    out=$(PATH=$bin:$real_path REQ_MIN_VERSION=([bash]=4.0 [curl]=7.0 [jq]=1.6); req_check_versions 2>&1); status=$?
    assert_eq "0" "$status" "a version that cannot be read does not stop req"
    fake_tool "$bin" jq "jq-1.5"
    out=$(PATH=$bin:$real_path bash "$ROOT/bin/req" run nothing.get.json 2>&1); status=$?
    assert_eq "1" "$status" "the real binary stops, req run included"
    assert_contains "jq: found 1.5" "$out" "and says why"
    out=$(PATH=$bin:$real_path bash "$ROOT/bin/req" --version 2>&1); status=$?
    assert_eq "0" "$status" "--version still answers"
    assert_contains "req " "$out" "with the version of req"
}

test_logo() {
    echo "ui: the logo"
    local old=$REQ_COLORS
    REQ_COLORS=1
    LC_ALL=C.UTF-8 req_logo
    assert_eq $'\033[36m{\033[32m❯\033[36m}\033[0m \033[1mReq\033[0m' "$REQ_LOGO" "the braces are cyan, the arrow green, Req bold"
    LC_ALL=C req_logo
    assert_eq $'\033[36m{\033[32m>\033[36m}\033[0m \033[1mReq\033[0m' "$REQ_LOGO" "outside UTF-8 the arrow is >"
    REQ_COLORS=0
    LC_ALL=C.UTF-8 req_logo; assert_eq "{❯} Req" "$REQ_LOGO" "without colors it is plain text"
    LC_ALL=C req_logo; assert_eq "{>} Req" "$REQ_LOGO" "plain text and no UTF-8: the arrow is >"
    REQ_COLORS=$old
}

test_colors() {
    echo "ui: colors"
    assert_eq "0" "$REQ_COLORS" "colors are off when NO_COLOR is set"
    assert_eq "" "$(req_color get)" "no color when disabled"
    assert_eq "GET" "$(req_paint_method get)" "uppercase method without color"
    REQ_COLORS=1
    assert_eq $'\033[32m' "$(req_color get)" "GET green"
    assert_eq $'\033[34m' "$(req_color post)" "POST blue"
    assert_eq $'\033[38;5;208m' "$(req_color put)" "PUT orange"
    assert_eq $'\033[38;5;130m' "$(req_color patch)" "PATCH brown"
    assert_eq $'\033[31m' "$(req_color delete)" "DELETE red"
    assert_eq $'\033[1;92m' "$(req_color sel)" "selection is bold bright green"
    assert_eq $'\033[36m' "$(req_color cyan)" "cyan"
    assert_eq $'\033[32m' "$(req_color green)" "green"
    assert_eq "" "$(req_method_color head)" "unknown method has no color"
}

test_confirm() {
    echo "ui: confirmation prompt"
    local out
    for answer in "" y Y yes YES; do
        printf '%s\n' "$answer" | req_confirm "Go?" >/dev/null
        assert_eq "0" "$?" "\"$answer\" means yes"
    done
    for answer in n N no NO; do
        printf '%s\n' "$answer" | req_confirm "Go?" >/dev/null
        assert_eq "1" "$?" "\"$answer\" means no"
    done
    req_confirm "Go?" </dev/null >/dev/null
    assert_eq "1" "$?" "end of input means no"
    out=$(printf 'maybe\ny\n' | req_confirm "Go?")
    assert_eq "2" "$(grep -o 'Go? \[Y/n\]' <<<"$out" | wc -l)" "asks again on an unrecognized answer"
}

test_trim_prompt() {
    echo "core: trim"
    assert_eq "a b" "$(req_trim "   a b  ")" "trims both ends"
    assert_eq "" "$(req_trim "   ")" "only whitespace"
    assert_eq "x" "$(req_trim "x")" "nothing to trim"
    echo "ui: prompt and confirm defaults"
    local out
    REQ_INPUT_FD=3 req_prompt "Name" "def" 3<<<"typed" >/dev/null
    assert_eq "typed" "$REQ_REPLY" "an answer replaces the default"
    REQ_INPUT_FD=3 req_prompt "Name" "def" 3<<<"" >/dev/null
    assert_eq "def" "$REQ_REPLY" "Enter picks the default"
    out=$(REQ_INPUT_FD=3 req_prompt "Name" "def" 3<<<"" )
    assert_eq "Name [def]: " "$out" "the prompt shows the default"
    REQ_INPUT_FD=3 req_prompt "Name" "" 3</dev/null >/dev/null; assert_eq "1" "$?" "end of input fails"
    REQ_INPUT_FD=3 req_confirm "Go?" n 3<<<"" >/dev/null; assert_eq "1" "$?" "Enter means no when the default is n"
    REQ_INPUT_FD=3 req_confirm "Go?" n 3<<<"y" >/dev/null; assert_eq "0" "$?" "y means yes when the default is n"
    out=$(REQ_INPUT_FD=3 req_confirm "Go?" n 3<<<"n"); assert_contains "[y/N]" "$out" "the hint shows the default"
}

test_abs_path() {
    echo "core: absolute paths"
    local d
    d=$(mktemp -d); mkdir -p "$d/sub"; : >"$d/sub/f.json"; ln -s "$d/sub" "$d/link"
    assert_eq "$d/sub/f.json" "$(req_abs_path "$d/sub/f.json")" "an absolute path stays"
    assert_eq "$d/sub/f.json" "$(cd "$d/sub" && req_abs_path f.json)" "a bare file name is resolved against the cwd"
    assert_eq "$d/sub/f.json" "$(cd "$d" && req_abs_path ./sub/../sub/f.json)" "dots are normalized"
    assert_eq "$d/sub/f.json" "$(req_abs_path "$d/link/f.json")" "directory symlinks are resolved"
    assert_eq "$d/sub/new.json" "$(req_abs_path "$d/sub/new.json")" "the file does not need to exist"
    assert_eq "$d/sub" "$(req_abs_path "$d/link")" "works for directories"
    assert_eq "/nope/x.json" "$(req_abs_path /nope/x.json)" "a missing directory leaves the path as given"
    rm -rf "$d"
}

test_missing_deps
test_check_deps_message
test_editor
test_editor_for_a_file
test_bash_check
test_versions
test_check_versions
test_colors
test_logo
test_confirm
test_trim_prompt
test_abs_path
test_summary
