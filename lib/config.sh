#!/usr/bin/env bash
# config.sh - the global configuration ($REQ_CONFIG_DIR/config, default ~/.req/config), a key=value file (format in
# home.sh). The project can have its own, projects/<id>/config, whose values win (REQ_CONFIG_LOCAL lists the keys it
# set). The known keys, their type, default and description live only in the tables below; the rest of req goes
# through them. Reading never blocks the menu: an unknown key, a value of the wrong type or a malformed line is a
# warning with the absolute path and the line number, and is ignored.

# Known keys, in listing order. Types: bool (yes or no), int (a whole number, 0 or more).
REQ_CONFIG_KEYS=(time_stats time_stat_total restore_cursor log log_request_limit max_redirects config_manual)
declare -gA REQ_CONFIG_TYPE=(
    [time_stats]=bool
    [time_stat_total]=bool
    [restore_cursor]=bool
    [log]=bool
    [log_request_limit]=int
    [max_redirects]=int
    [config_manual]=bool
)
declare -gA REQ_CONFIG_DEFAULT=(
    [time_stats]=yes
    [time_stat_total]=yes
    [restore_cursor]=yes
    [log]=no
    [log_request_limit]=500
    [max_redirects]=10
    [config_manual]=no
)
# shellcheck disable=SC2034  # read by :config
declare -gA REQ_CONFIG_DESC=(
    [time_stats]="show the timing profile after a request runs"
    [time_stat_total]="show the total time line after a request runs"
    [restore_cursor]="reopen the menu where it was left"
    [log]="write the requests and responses to the project's log"
    [log_request_limit]="lines kept in the log, the oldest go first (0: no limit)"
    [max_redirects]="most redirects followed by a request with follow_redirects"
    [config_manual]="edit a request in your editor (\$VISUAL, \$EDITOR) with :e, instead of the field menu"
)

# The environment variables req reads, "NAME|default|description", in listing order. With the settings above they are
# what :flags and req --help list, so a new setting or variable is written here or in the tables above and nowhere else.
# shellcheck disable=SC2034  # read by req_flags_text
REQ_FLAG_VARS=(
    "REQ_ENV|default|the environment in use, whose vars file fills \${key} (:env changes it for the session)"
    "REQ_CONFIG_DIR|~/.req|the central directory: the global config, the projects and their environments"
    "REQ_TIMEOUT|60|seconds a request may take when it has no timeout of its own"
    "REQ_CONNECT_TIMEOUT|10|seconds allowed to connect"
    "REQ_VERBOSE|0|1 shows each request sent (>>) and response received (<<); :v switches it"
    "VISUAL|-|the editor of :vars, of the raw data and, with config_manual=yes, of :e (it wins over EDITOR)"
    "EDITOR|-|the editor when VISUAL is not set; without both, vim or nano"
    "PAGER|less|the pager of the response view (v)"
    "NO_COLOR|-|any value turns the colors off"
)

declare -gA REQ_CONFIG=()       # values of the loaded files (key -> value)
declare -gA REQ_CONFIG_LOCAL=() # keys whose value comes from the project's file

req_config_file() {
    printf '%s/config' "$(req_config_dir)"
}

req_config_local_file() {
    req_project_state_dir "$REQ_PROJECT_ID" config
}

req_config_known() {
    [[ -n ${REQ_CONFIG_TYPE[$1]+x} ]]
}

req_config_valid() {
    req_config_known "$1" || return 1
    case ${REQ_CONFIG_TYPE[$1]} in
        bool) [[ $2 == yes || $2 == no ]] ;;
        int)  [[ $2 =~ ^[0-9]{1,9}$ ]] ;;
        *)    return 1 ;;
    esac
}

# req_config_expect <key> - prints what the key accepts, for error messages.
req_config_expect() {
    case ${REQ_CONFIG_TYPE[$1]-} in
        bool) printf 'yes or no' ;;
        int)  printf 'a whole number (0 or more)' ;;
    esac
}

# req_config_load - fills REQ_CONFIG from the global file and then, with a project open, from its own file,
# which wins.
req_config_load() {
    local status=0
    req_config_load_file "$(req_config_file)" || status=1
    req_config_load_local || status=1
    return "$status"
}

# req_config_load_local - layers the open project's file over what is loaded; nothing without a project or
# without the file.
req_config_load_local() {
    REQ_CONFIG_LOCAL=()
    [[ -n $REQ_PROJECT_ID ]] || return 0
    req_config_load_file "$(req_config_local_file)" overlay
}

# req_config_load_file <file> [overlay] - fills REQ_CONFIG with the file's values (emptied first, unless
# "overlay": then the values replace the loaded ones and their keys go in REQ_CONFIG_LOCAL). A missing file
# is fine; problems are warnings and the status is 1 when there was any. The first line of a repeated key
# wins.
req_config_load_file() {
    local file=$1 line n=0 abs status=0
    local -A seen=()
    if [[ ${2-} != overlay ]]; then REQ_CONFIG=(); REQ_CONFIG_LOCAL=(); fi
    [[ -f $file ]] || return 0
    abs=$(req_abs_path "$file")
    while IFS= read -r line || [[ -n $line ]]; do
        n=$(( n + 1 ))
        if ! req_kv_parse_line "$line"; then
            line=${line%$'\r'}; line=${line#"${line%%[![:space:]]*}"}
            [[ -z $line || $line == \#* ]] && continue
            req_warn "$abs:$n: expected key=value; line ignored"
            status=1; continue
        fi
        if ! req_config_known "$REQ_KV_KEY"; then
            req_warn "$abs:$n: unknown setting \"$REQ_KV_KEY\" (known: ${REQ_CONFIG_KEYS[*]}); ignored"
            status=1; continue
        fi
        [[ -n ${seen[$REQ_KV_KEY]+x} ]] && continue
        if ! req_config_valid "$REQ_KV_KEY" "$REQ_KV_VALUE"; then
            req_warn "$abs:$n: $REQ_KV_KEY must be $(req_config_expect "$REQ_KV_KEY"), not \"$REQ_KV_VALUE\"; ignored"
            status=1; continue
        fi
        seen[$REQ_KV_KEY]=1
        REQ_CONFIG[$REQ_KV_KEY]=$REQ_KV_VALUE
        # shellcheck disable=SC2034  # read by the settings screen (nav.sh)
        [[ ${2-} == overlay ]] && REQ_CONFIG_LOCAL[$REQ_KV_KEY]=1
    done <"$file"
    return "$status"
}

# req_config_get <key> - the loaded value, else the default; fails for an unknown key.
req_config_get() {
    req_config_known "$1" || return 1
    printf '%s\n' "${REQ_CONFIG[$1]-${REQ_CONFIG_DEFAULT[$1]}}"
}

# req_flags_text - the text of :flags and of req --help, plain lines: every setting (type, default and what it does)
# and every environment variable. It reads only the tables, never a file, so it works before the settings are loaded.
req_flags_text() {
    local key w=0 dw=0 kind row name def desc
    for key in "${REQ_CONFIG_KEYS[@]}"; do
        (( ${#key} > w )) && w=${#key}
        (( ${#REQ_CONFIG_DEFAULT[$key]} > dw )) && dw=${#REQ_CONFIG_DEFAULT[$key]}
    done
    for row in "${REQ_FLAG_VARS[@]}"; do
        name=${row%%|*}; def=${row#*|}; def=${def%%|*}
        (( ${#name} > w )) && w=${#name}
        (( ${#def} > dw )) && dw=${#def}
    done
    printf 'Settings (:config, or key=value in ~/.req/config and in the project'"'"'s config)\n'
    for key in "${REQ_CONFIG_KEYS[@]}"; do
        case ${REQ_CONFIG_TYPE[$key]} in bool) kind="yes|no" ;; *) kind="number" ;; esac
        printf '  %-*s  %-6s  default %-*s  %s\n' "$w" "$key" "$kind" "$dw" "${REQ_CONFIG_DEFAULT[$key]}" "${REQ_CONFIG_DESC[$key]}"
    done
    printf 'Environment variables\n'
    for row in "${REQ_FLAG_VARS[@]}"; do
        name=${row%%|*}; row=${row#*|}; def=${row%%|*}; desc=${row#*|}
        printf '  %-*s  %-6s  default %-*s  %s\n' "$w" "$name" "" "$dw" "$def" "$desc"
    done
}
