#!/usr/bin/env bash
# wizard.sh - interactive prompts to create, edit and copy requests and directories. All answers come from
# REQ_INPUT_FD, so the flows can be driven by tests. An empty name (or end of input) cancels a flow; any other
# prompt accepts its default with Enter.

REQ_REPLY_JSON="{}"     # last object built by req_ask_pairs / req_ask_preset
REQ_PRESET=none         # format chosen by the last req_ask_preset: json, text, html or none
REQ_LAST_FILE=""        # last request file written by a wizard
REQ_LAST_DIR=""         # last directory created by a wizard
REQ_LAST_HOST=""        # host of the last request created or edited in this session: the default of the next Host prompt

req_cancelled() {
    printf 'Cancelled.\n'
    return 1
}

# req_ask_name <default> [what] [example] - asks for a slug; empty cancels (only without a default). The
# prompt gives an example slug, "list-users" unless another is given.
req_ask_name() {
    local def=${1-} what=${2:-Name} example=${3:-list-users} label
    label="$what (a slug, e.g. $example)"
    [[ -z $def ]] && label+=" - empty to cancel"
    while :; do
        req_prompt "$label" "$def" || return 1
        [[ -n $REQ_REPLY ]] || return 1
        req_valid_name "$REQ_REPLY" && return 0
        req_err "invalid name: use lowercase letters, digits and hyphens"
    done
}

req_ask_method() {
    local def=${1:-GET}
    while :; do
        req_prompt "Method (${REQ_METHODS[*]})" "$def" || return 1
        if req_valid_method "$REQ_REPLY"; then
            REQ_REPLY=${REQ_REPLY^^}
            return 0
        fi
        req_err "invalid method: $REQ_REPLY"
    done
}

# req_ask_host <default> - asks for the host of a request: the scheme, the authority and an optional base path
# (https://api.example.com/v1), or a ${key}. It is required, so an empty answer is asked again. The caller gives the
# default: :n gives REQ_LAST_HOST (the host is edited once and the uri often, so the next request offers the last
# host), :e the host of the request.
req_ask_host() {
    local def=$1
    while :; do
        req_prompt "Host (e.g. https://api.example.com)" "$def" || return 1
        [[ -n $REQ_REPLY ]] && return 0
        req_err "the host is required"
    done
}

# req_ask_uri <default> - asks for the uri of a request, the path with its optional query (/users?active=1). It is
# required and starts with "/" or with a ${key}; any other answer is asked again. The caller gives the default.
req_ask_uri() {
    local def=$1
    while :; do
        req_prompt "URI (the path, e.g. /users)" "$def" || return 1
        case $REQ_REPLY in
            "") req_err "the uri is required" ;;
            /*|\$\{*) return 0 ;;
            *) req_err 'the uri must start with "/" (the path of the request, such as /users)' ;;
        esac
    done
}

# shellcheck disable=SC2034  # REQ_ADDR_HOST and REQ_ADDR_URI are read by the callers
# req_split_address <url> - splits an address typed as one text into REQ_ADDR_HOST and REQ_ADDR_URI (no subshell).
# The host is what comes before the path: the scheme, if there is "://", and the authority up to the first "/",
# "?" or "#"; the uri is the rest, with a "/" put before it when it starts with "?" or "#", and "/" alone when
# there is nothing after the host. A ${key} placeholder has no "/" in it, so a host kept in a variable splits too.
req_split_address() {
    local url=$1 head="" rest=$1 auth
    if [[ $url == *"://"* ]]; then head=${url%%://*}://; rest=${url#*://}; fi
    auth=${rest%%[/?#]*}
    REQ_ADDR_HOST=$head$auth
    REQ_ADDR_URI=${rest#"$auth"}
    [[ -n $REQ_ADDR_URI ]] || REQ_ADDR_URI=/
    [[ $REQ_ADDR_URI == /* ]] || REQ_ADDR_URI=/$REQ_ADDR_URI
    return 0
}

req_preset_headers() {
    local ct
    case $1 in
        json) ct=application/json ;;
        text) ct=text/plain ;;
        html) ct=text/html ;;
        *)    printf '{}'; return 0 ;;
    esac
    jq -cn --arg ct "$ct" '{"Content-Type": $ct, "Accept": $ct}'
}

# req_ask_preset - asks for json, text, html or none; the headers object goes to REQ_REPLY_JSON and the
# choice to REQ_PRESET.
req_ask_preset() {
    local choice
    while :; do
        req_prompt "Format preset: 1) json  2) text  3) html  4) none" "4" || return 1
        case ${REQ_REPLY,,} in
            1|json) choice=json ;;
            2|text) choice=text ;;
            3|html) choice=html ;;
            4|none) choice=none ;;
            *) req_err "choose 1-4"; continue ;;
        esac
        REQ_PRESET=$choice
        REQ_REPLY_JSON=$(req_preset_headers "$choice")
        return 0
    done
}

# req_ask_pairs <title> <json> - edits an object of simple values, the same way for headers, query and
# parameters: "key=value" sets an entry (split at the first "=", so a value may hold "=" and ":"), "-key"
# removes it, an empty line finishes. The result goes to REQ_REPLY_JSON.
req_ask_pairs() {
    local title=$1 json=${2:-"{}"} line key val
    printf '%s: key=value per line, "-key" removes, empty line to finish\n' "$title"
    while :; do
        req_prompt "  $title" "" || break
        line=$(req_trim "$REQ_REPLY")
        [[ -n $line ]] || break
        if [[ $line == -* ]]; then
            key=$(req_trim "${line#-}")
            json=$(jq -c --arg k "$key" 'del(.[$k])' <<<"$json")
            continue
        fi
        if [[ $line != *=* ]]; then
            req_err "expected key=value"
            continue
        fi
        key=$(req_trim "${line%%=*}")
        val=$(req_trim "${line#*=}")
        if [[ -z $key ]]; then
            req_err "the key cannot be empty"
            continue
        fi
        json=$(jq -c --arg k "$key" --arg v "$val" '. + {($k): $v}' <<<"$json")
    done
    REQ_REPLY_JSON=$json
}

# req_raw_text <json value> - raw_data as editable text: indented JSON for an object or list, the string
# itself otherwise.
req_raw_text() {
    [[ -n ${1-} ]] || return 0
    if [[ $(jq -r type <<<"$1") == string ]]; then jq -r . <<<"$1"; else jq . <<<"$1"; fi
}

# req_ask_raw_data <current> [ask] - edits the raw body (<current> is the JSON value stored, "" when none)
# in the external editor, or on one prompt line without one. An empty result clears it. An object or list is
# stored as native JSON, any other text as a string, but with [ask] 1 (the default) the user is first
# offered to edit it again, since it was probably meant as JSON. Status 0 with REQ_REPLY_JSON holding the
# new value ("" clears); status 1 keeps it as is.
req_ask_raw_data() {
    local text native status ask=${2:-1}
    text=$(req_raw_text "${1-}")
    while :; do
        if req_edit_text "$text" .json; then
            text=$REQ_EDIT_TEXT
        else
            status=$?
            if (( status == 1 )); then req_err "the editor failed; raw data left as it was"; return 1; fi
            local def=$text
            [[ $def == *$'\n'* ]] && def=$(jq -c . <<<"$def" 2>/dev/null || tr '\n' ' ' <<<"$def")
            req_prompt "Raw data on one line (- clears; set an editor with \$EDITOR for more)" "$def" || return 1
            text=$REQ_REPLY
            [[ $text == - ]] && text=""
        fi
        if [[ -z $(req_trim "$text") ]]; then REQ_REPLY_JSON=""; return 0; fi
        native=$(jq -c 'select(type == "object" or type == "array")' <<<"$text" 2>/dev/null)
        if [[ -n $native ]]; then REQ_REPLY_JSON=$native; return 0; fi
        if (( ask )); then
            req_prompt "Not a JSON object or list: 1) edit again  2) keep as text  3) discard" "1" || return 1
            case ${REQ_REPLY,,} in
                1|e|edit) continue ;;
                3|d|discard) return 1 ;;
                2|k|keep|t|text) ;;
                *) req_err "choose 1-3"; continue ;;
            esac
        fi
        REQ_REPLY_JSON=$(jq -cn --arg t "$text" '$t')
        return 0
    done
}

req_wizard_new() {
    local dir=$1 name method host uri desc="" headers="{}" query="{}" params="{}" raw="" json target
    req_ask_name "" || { req_cancelled; return 1; }
    name=$REQ_REPLY
    req_ask_method GET || { req_cancelled; return 1; }
    method=$REQ_REPLY
    target=$dir/$(req_request_filename "$name" "$method")
    [[ ! -e $target ]] || { req_err "$target already exists"; return 1; }
    req_ask_host "$REQ_LAST_HOST" || { req_cancelled; return 1; }
    host=$REQ_REPLY
    req_ask_uri "" || { req_cancelled; return 1; }
    uri=$REQ_REPLY

    if req_confirm "Add optional fields (description, headers, query, parameters)?" n; then
        req_prompt "Description" "" && desc=$REQ_REPLY
        REQ_PRESET=none
        req_ask_preset && headers=$REQ_REPLY_JSON
        req_ask_pairs "Headers" "$headers" && headers=$REQ_REPLY_JSON
        req_ask_pairs "Query" "{}" && query=$REQ_REPLY_JSON
        case $method in
            POST|PUT|PATCH)
                # With a format preset the body is usually raw: offer the editor first, and
                # ask for form parameters only when it is declined (or there is no preset).
                if [[ $REQ_PRESET != none ]] &&
                   req_confirm "Write the body (raw data) in your editor?" y; then
                    # Only JSON is questioned when the text is not an object or list.
                    local ask=0; [[ $REQ_PRESET == json ]] && ask=1
                    req_ask_raw_data "" "$ask" && raw=$REQ_REPLY_JSON
                else
                    req_ask_pairs "Parameters" "{}" && params=$REQ_REPLY_JSON
                fi ;;
        esac
    fi

    json=$(jq -cn --arg d "$desc" --argjson h "$headers" --argjson q "$query" --argjson p "$params" \
        --arg r "$raw" \
        '{description: $d, headers: $h, query: $q, parameters: $p}
         + (if $r == "" then {} else {raw_data: ($r | fromjson)} end)')
    REQ_LAST_FILE=$(req_request_write "$dir" "$name" "$method" "$host" "$uri" "$json") || return 1
    REQ_LAST_HOST=$host
    printf 'Created %s\n' "$REQ_LAST_FILE"
}

req_edit_show() {
    jq -r "$REQ_JQ_ADDRESS"'
        def count: length | if . == 1 then "1 entry" else "\(.) entries" end;
        "  1) name         \(.name)",
        "  2) method       \(.method)",
        "  3) host         \(.host // "")",
        "  4) uri          \(.uri // "")",
        "  5) description  \(.description // "")",
        "  6) headers      \((.headers // {}) | count)",
        "  7) query        \((.query // {}) | count)",
        "  8) parameters   \((.parameters // {}) | count)",
        "  9) raw data     \(.raw_data // "" | if . == "" then "none"
                              elif type == "string" then "text, \(length) chars"
                              elif type == "array" then "JSON list, \(length) items"
                              else "JSON object, \(length) keys" end)"' <<<"$1"
}

# req_wizard_clear - clears the visible screen (the scrollback is kept) and puts the cursor at the top, so the menu of the
# edit starts at the top of the terminal at every turn. Nothing is printed outside a terminal.
req_wizard_clear() {
    [[ -t 1 ]] && printf '\033[H\033[2J'
    return 0
}

# req_wizard_edit_manual <file> - :e with config_manual=yes. The request is opened in the editor (req_edit_file: $VISUAL,
# $EDITOR, vim or nano) as a copy in a scratch directory, under the file's own name, and the original is touched only when
# the copy is good: name, method, host and uri are read from it, the rest is kept, and it is written as the field menu
# writes it (req_request_write: the same validation), renamed when the name or the method changed, and refused when the
# new name already exists. When it is not good the problems are shown (invalid JSON comes with the line) and the editor
# opens again on the same text, or the edit is dropped with q. Status 0 when saved (REQ_LAST_FILE is the file), else 1.
req_wizard_edit_manual() {
    local file=$1 dir base scratch work json="" err name method host uri fields target newfile status
    dir=$(dirname "$file"); base=$(basename "$file")
    scratch=$(mktemp -d) || { req_err "cannot make a scratch directory"; return 1; }
    work=$scratch/$base
    cp -- "$file" "$work" || { rm -rf "$scratch"; req_err "cannot read $file"; return 1; }
    while :; do
        req_edit_file "$work" vim nano; status=$?
        case $status in
            2) rm -rf "$scratch"
               req_err "no editor found (tried \$VISUAL, \$EDITOR, vim and nano): set \$EDITOR, or turn config_manual off"
               return 1 ;;
            1) rm -rf "$scratch"; req_err "the editor failed; $(req_abs_path "$file") is as it was"; return 1 ;;
        esac
        if cmp -s -- "$file" "$work"; then rm -rf "$scratch"; printf 'No changes.\n'; return 1; fi
        if ! json=$(jq -c 'if type == "object" then . else error("the root must be a JSON object") end' "$work" 2>&1); then
            err=${json//$'\n'/ }; err=${err#jq: error (at *): }
            req_err "$(req_abs_path "$file"): invalid JSON: ${err//$work/the edit}"
        else
            name=$(jq -r '.name // ""' <<<"$json"); method=$(jq -r '.method // ""' <<<"$json")
            host=$(jq -r '.host // ""' <<<"$json"); uri=$(jq -r '.uri // ""' <<<"$json")
            fields=$(jq -c 'del(.name, .method, .host, .uri)' <<<"$json")
            target=$dir/$(req_request_filename "$name" "$method")
            if [[ $target != "$file" && -e $target ]]; then
                req_err "$target already exists"
            elif newfile=$(req_request_write "$dir" "$name" "$method" "$host" "$uri" "$fields"); then
                [[ $newfile == "$file" ]] || rm -f "$file"
                REQ_LAST_FILE=$newfile
                REQ_LAST_HOST=$host
                rm -rf "$scratch"
                printf 'Saved %s\n' "$newfile"
                return 0
            fi
        fi
        req_prompt "Enter edits again, q drops the edit" "" || { rm -rf "$scratch"; req_cancelled; return 1; }
        if [[ ${REQ_REPLY,,} == q ]]; then rm -rf "$scratch"; req_cancelled; return 1; fi
    done
}

# req_wizard_edit <file> - field menu for a request; changing the name or the method renames the file. With
# config_manual=yes it hands over to req_wizard_edit_manual (the editor). Status 0 after saving, 1 when cancelled.
req_wizard_edit() {
    local file=$1 dir json name method host uri target fields newfile cur ask clear=1
    if [[ $(req_config_get config_manual) == yes ]]; then req_wizard_edit_manual "$file"; return; fi
    dir=$(dirname "$file")
    req_request_check "$file" 2>/dev/null || {
        req_err "cannot edit an invalid request, fix the file first: $(req_abs_path "$file")"; return 1; }
    json=$(<"$file")
    if jq -e 'has("url")' >/dev/null <<<"$json"; then       # a request that still has the url: split it
        req_split_address "$(jq -r .url <<<"$json")"
        json=$(jq -c --arg h "$REQ_ADDR_HOST" --arg u "$REQ_ADDR_URI" 'del(.url) | .host = $h | .uri = $u' <<<"$json")
    fi

    while :; do
        # Every turn starts on a clean screen, so the menu is at the top; after an error the screen stays, or the
        # message would be gone before it is read.
        (( clear )) && req_wizard_clear
        clear=1
        printf 'Editing %s\n' "${file##*/}"
        req_edit_show "$json"
        req_prompt "Field to edit (1-9), s to save, q to cancel" "" || { req_cancelled; return 1; }
        case ${REQ_REPLY,,} in
            1) req_ask_name "$(jq -r .name <<<"$json")" &&
                   json=$(jq -c --arg v "$REQ_REPLY" '.name = $v' <<<"$json") ;;
            2) req_ask_method "$(jq -r .method <<<"$json")" &&
                   json=$(jq -c --arg v "$REQ_REPLY" '.method = $v' <<<"$json") ;;
            3) req_ask_host "$(jq -r '.host // ""' <<<"$json")" &&
                   json=$(jq -c --arg v "$REQ_REPLY" '.host = $v' <<<"$json") ;;
            4) req_ask_uri "$(jq -r '.uri // ""' <<<"$json")" &&
                   json=$(jq -c --arg v "$REQ_REPLY" '.uri = $v' <<<"$json") ;;
            5) cur=$(jq -r '.description // ""' <<<"$json")
               if req_prompt "Description (- clears)" "$cur"; then
                   [[ $REQ_REPLY == - ]] && REQ_REPLY=""
                   json=$(jq -c --arg v "$REQ_REPLY" '.description = $v' <<<"$json")
               fi ;;
            6) req_ask_pairs "Headers" "$(jq -c '.headers // {}' <<<"$json")" &&
                   json=$(jq -c --argjson v "$REQ_REPLY_JSON" '.headers = $v' <<<"$json") ;;
            7) req_ask_pairs "Query" "$(jq -c '.query // {}' <<<"$json")" &&
                   json=$(jq -c --argjson v "$REQ_REPLY_JSON" '.query = $v' <<<"$json") ;;
            8) req_ask_pairs "Parameters" "$(jq -c '.parameters // {}' <<<"$json")" &&
                   json=$(jq -c --argjson v "$REQ_REPLY_JSON" '.parameters = $v' <<<"$json") ;;
            9) cur=$(jq -c '.raw_data // ""' <<<"$json")
               [[ $cur == '""' ]] && cur=""
               # Free text is not questioned when the request declares a non-JSON Content-Type.
               ask=$(jq -r '[(.headers // {}) | to_entries[] | select(.key | ascii_downcase == "content-type")
                             | .value | tostring | ascii_downcase] as $c
                            | if ($c | length) > 0 and ($c | all(contains("json") | not)) then 0 else 1 end' <<<"$json")
               if req_ask_raw_data "$cur" "$ask"; then
                   if [[ -z $REQ_REPLY_JSON ]]; then
                       json=$(jq -c 'del(.raw_data)' <<<"$json")
                   else
                       json=$(jq -c --argjson v "$REQ_REPLY_JSON" '.raw_data = $v' <<<"$json")
                   fi
               fi ;;
            s|save)
                name=$(jq -r .name <<<"$json"); method=$(jq -r '.method | ascii_upcase' <<<"$json")
                host=$(jq -r .host <<<"$json"); uri=$(jq -r .uri <<<"$json")
                target=$dir/$(req_request_filename "$name" "$method")
                if [[ $target != "$file" && -e $target ]]; then
                    req_err "$target already exists"
                    clear=0
                    continue
                fi
                fields=$(jq -c 'del(.name, .method, .host, .uri)' <<<"$json")
                newfile=$(req_request_write "$dir" "$name" "$method" "$host" "$uri" "$fields") || { clear=0; continue; }
                [[ $newfile == "$file" ]] || rm -f "$file"
                REQ_LAST_FILE=$newfile
                REQ_LAST_HOST=$host
                printf 'Saved %s\n' "$newfile"
                return 0 ;;
            q|quit|cancel) req_cancelled; return 1 ;;
            *) req_err "choose 1-9, s or q"; clear=0 ;;
        esac
    done
}

# req_wizard_copy_request <file> [name] - copies a request under a new name, asked for
# (default <name>-copy) unless given; no edit follows. REQ_LAST_FILE is the copy.
req_wizard_copy_request() {
    local file=$1 name=${2-} dir oname method host uri fields target
    dir=$(dirname "$file")
    req_request_check "$file" 2>/dev/null || {
        req_err "cannot copy an invalid request, fix the file first: $(req_abs_path "$file")"; return 1; }
    oname=$(req_request_get "$file" name)
    method=$(req_request_get "$file" method); method=${method^^}
    host=$(req_request_get "$file" host); uri=$(req_request_get "$file" uri)
    fields=$(jq -c 'del(.name, .method, .host, .uri)' "$file")

    if [[ -z $name ]]; then
        while :; do
            req_ask_name "$oname-copy" || { req_cancelled; return 1; }
            target=$dir/$(req_request_filename "$REQ_REPLY" "$method")
            [[ ! -e $target ]] && break
            req_err "$target already exists"
        done
        name=$REQ_REPLY
    else
        req_valid_name "$name" || {
            req_err "invalid name: \"$name\" (use lowercase letters, digits and hyphens)"; return 1; }
        target=$dir/$(req_request_filename "$name" "$method")
        [[ ! -e $target ]] || { req_err "$target already exists"; return 1; }
    fi
    REQ_LAST_FILE=$(req_request_write "$dir" "$name" "$method" "$host" "$uri" "$fields") || return 1
    printf 'Created %s\n' "$REQ_LAST_FILE"
}

# req_wizard_duplicate <file> - copies a request under a new name, then opens the edit menu on the copy;
# cancelling the edit keeps the copy.
req_wizard_duplicate() {
    req_wizard_copy_request "$1" || return 1
    req_wizard_edit "$REQ_LAST_FILE"
    return 0
}

# req_wizard_mkdir <parent> [name] - creates a directory inside <parent>; the name is asked for unless
# given. REQ_LAST_DIR is the new directory.
req_wizard_mkdir() {
    local parent=$1 name=${2-}
    if [[ -z $name ]]; then
        req_ask_name "" "Directory name" || { req_cancelled; return 1; }
        name=$REQ_REPLY
    fi
    req_valid_name "$name" || {
        req_err "invalid directory name: \"$name\" (use a slug: lowercase letters, digits and hyphens)"
        return 1; }
    [[ ! -e $parent/$name ]] || { req_err "$parent/$name already exists"; return 1; }
    mkdir "$parent/$name" 2>/dev/null || { req_err "cannot create $parent/$name"; return 1; }
    REQ_LAST_DIR=$parent/$name
    printf 'Created directory %s\n' "$REQ_LAST_DIR"
}

# req_wizard_rename_dir <directory> [name] - renames a directory; the name is asked for unless given. Status
# 0 after renaming, REQ_LAST_DIR is the new path. An unchanged name returns 1 without touching anything.
req_wizard_rename_dir() {
    local dir=${1%/} name=${2-} target
    [[ -d $dir ]] || { req_err "directory does not exist: $dir"; return 1; }
    if [[ -z $name ]]; then
        req_ask_name "${dir##*/}" "New directory name" || { req_cancelled; return 1; }
        name=$REQ_REPLY
    fi
    req_valid_name "$name" || {
        req_err "invalid directory name: \"$name\" (use a slug: lowercase letters, digits and hyphens)"
        return 1; }
    dir=$(req_abs_path "$dir")
    target=${dir%/*}/$name
    if [[ $target == "$dir" ]]; then
        printf 'Name unchanged.\n'
        return 1
    fi
    [[ ! -e $target ]] || { req_err "$target already exists"; return 1; }
    mv -- "$dir" "$target" 2>/dev/null || { req_err "cannot rename $dir"; return 1; }
    REQ_LAST_DIR=$target
    printf 'Renamed %s to %s\n' "$dir" "$target"
}

# req_wizard_copy_dir <directory> [name] - copies a directory with everything inside it, next to the
# original; the name is asked for (default <name>-copy) unless given. Status 0 after copying, REQ_LAST_DIR
# is the copy.
req_wizard_copy_dir() {
    local dir=${1%/} name=${2-} target
    [[ -d $dir ]] || { req_err "directory does not exist: $dir"; return 1; }
    dir=$(req_abs_path "$dir")
    if [[ -z $name ]]; then
        while :; do
            req_ask_name "${dir##*/}-copy" "Name of the copy" || { req_cancelled; return 1; }
            [[ ! -e ${dir%/*}/$REQ_REPLY ]] && break
            req_err "${dir%/*}/$REQ_REPLY already exists"
        done
        name=$REQ_REPLY
    fi
    req_valid_name "$name" || {
        req_err "invalid directory name: \"$name\" (use a slug: lowercase letters, digits and hyphens)"
        return 1; }
    target=${dir%/*}/$name
    [[ ! -e $target ]] || { req_err "$target already exists"; return 1; }
    cp -RP -- "$dir" "$target" 2>/dev/null || {
        rm -rf -- "$target"; req_err "cannot copy $dir"; return 1; }
    REQ_LAST_DIR=$target
    printf 'Copied %s to %s\n' "$dir" "$target"
}

# req_wizard_remove_request <file> - asks "[y/N]" and removes the file; works for invalid requests too.
# Anything but "y" keeps it. Status 0 after removing, REQ_LAST_FILE is the removed path.
req_wizard_remove_request() {
    local file=$1
    [[ -f $file ]] || { req_err "request not found: $file"; return 1; }
    printf 'Remove %s\n' "$(req_abs_path "$file")"
    if ! req_confirm "Remove this request?" n; then
        printf 'Kept.\n'
        return 1
    fi
    rm -f -- "$file" 2>/dev/null || { req_err "cannot remove $file"; return 1; }
    REQ_LAST_FILE=$file
    printf 'Removed %s\n' "$file"
}

# req_wizard_remove_dir <directory> <workspace> - removes a directory and everything in it, after a red
# warning with the full path and the size of the contents and a "[y/N]" (default no). Only a directory
# strictly inside the workspace (physical path) is ever deleted, and never a link: the workspace, its
# parents, anything outside it and links are refused. Status 0 after removing, REQ_LAST_DIR is the
# directory.
req_wizard_remove_dir() {
    local dir=${1%/} root abs files dirs red reset
    [[ -d $dir ]] || { req_err "directory does not exist: $dir"; return 1; }
    abs=$(req_abs_path "$dir")
    root=$(cd -P "$2" 2>/dev/null && pwd) || { req_err "workspace not found: $2"; return 1; }
    if [[ -L $dir ]]; then
        req_err "refusing to remove $abs: it is a symbolic link (links are not accepted)"
        return 1
    fi
    if [[ $abs != "$root"/?* ]]; then
        req_err "refusing to remove $abs: it is not a directory inside the workspace ($root)"
        return 1
    fi
    red=$(req_color err); reset=$(req_color reset)
    files=$(find "$abs" -mindepth 1 ! -type d | wc -l)
    dirs=$(find "$abs" -mindepth 1 -type d | wc -l)
    printf '%sRemove the directory %s and everything inside it: %d files in %d subdirectories. This cannot be undone.%s\n' \
        "$red" "$abs" "${files//[[:space:]]/}" "${dirs//[[:space:]]/}" "$reset"
    if ! req_confirm "Remove it?" n; then
        printf 'Kept.\n'
        return 1
    fi
    rm -rf -- "$abs" 2>/dev/null
    [[ ! -e $abs ]] || { req_err "could not remove everything in $abs"; return 1; }
    REQ_LAST_DIR=$dir
    printf 'Removed %s\n' "$abs"
}
