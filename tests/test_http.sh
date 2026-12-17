#!/usr/bin/env bash
# Tests for lib/http.sh. The execution ones use tests/mock_server.py (needs python3).

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$ROOT/tests/helpers.sh"
source "$ROOT/lib/core.sh"
source "$ROOT/lib/ui.sh"
source "$ROOT/lib/store.sh"
source "$ROOT/lib/home.sh"
source "$ROOT/lib/config.sh"
source "$ROOT/lib/env.sh"
source "$ROOT/lib/log.sh"
source "$ROOT/lib/http.sh"
source "$ROOT/lib/notification.sh"

TMP=$(mktemp -d)
export REQ_CONFIG_DIR=$TMP/cfg      # never touch the real ~/.req
SERVER_PID=""
cleanup() { [[ -n $SERVER_PID ]] && kill "$SERVER_PID" 2>/dev/null; rm -rf "$TMP"; }
trap cleanup EXIT

# has_arg <arg> - succeeds if REQ_CURL_ARGS contains exactly that argument.
has_arg() {
    local a
    for a in "${REQ_CURL_ARGS[@]}"; do [[ $a == "$1" ]] && return 0; done
    return 1
}

# arg_after <arg> - the curl argument that follows <arg>.
arg_after() {
    local i
    for i in "${!REQ_CURL_ARGS[@]}"; do
        [[ ${REQ_CURL_ARGS[$i]} == "$1" ]] && { printf '%s' "${REQ_CURL_ARGS[$(( i + 1 ))]}"; return 0; }
    done
    return 1
}

test_url() {
    echo "http: url and querystring"
    assert_eq "http://x/a?b=1&c=a%20b" "$(req_build_url '{"host":"http://x","uri":"/a","query":{"b":1,"c":"a b"}}')" "appends the query with encoding"
    assert_eq "http://x/a?z=9&b=1" "$(req_build_url '{"host":"http://x","uri":"/a?z=9","query":{"b":1}}')" "uses & when there is already a ?"
    assert_eq "http://x/a" "$(req_build_url '{"host":"http://x","uri":"/a"}')" "no query"
    local out; out=$(req_build_url '{"method":"GET"}' 2>&1); assert_eq "1" "$?" "a missing url fails"
    assert_contains 'no address' "$out" "error says there is no address"
}

test_nested_query() {
    echo "http: nested query"
    assert_eq "http://x/a?f%5Ba%5D=1&f%5Bb%5D%5Bc%5D=x%20y&t%5B%5D=1&t%5B%5D=2&n=3" "$(req_build_url '{"host":"http://x","uri":"/a","query":{"f":{"a":1,"b":{"c":"x y"}},"t":[1,2],"e":{},"n":3}}')" "objects become f[a], lists t[], keys are encoded, empty ones vanish"
    assert_eq "http://x/a?z=1&q=2" "$(req_build_url '{"host":"http://x","uri":"/a?z=1","query":{"q":2}}')" "a flat query is unchanged"
}

test_args() {
    echo "http: curl arguments"
    req_build_curl_args '{"method":"get","host":"http://x","uri":"/","headers":{"X-A":"1","Accept":"text/html"}}'
    has_arg -X && has_arg GET && has_arg "X-A: 1" && has_arg "Accept: text/html" && has_arg http://x/
    assert_eq "0" "$?" "method, headers and address"
    assert_eq "" "$REQ_BODY" "GET has no body"

    req_build_curl_args '{"method":"get","host":"http://x","uri":"/"}'
    assert_eq "60" "$(arg_after --max-time)" "the default maximum time is 60 s"
    REQ_TIMEOUT=20 req_build_curl_args '{"method":"get","host":"http://x","uri":"/"}'
    assert_eq "20" "$(arg_after --max-time)" "REQ_TIMEOUT changes it"
    REQ_TIMEOUT=20 req_build_curl_args '{"method":"get","host":"http://x","uri":"/","timeout":2.5}'
    assert_eq "2.5" "$(arg_after --max-time)" "the request's timeout wins over REQ_TIMEOUT"

    req_build_curl_args '{"method":"get","host":"http://x","uri":"/"}'
    has_arg -L; assert_eq "1" "$?" "redirects are not followed by default"
    req_build_curl_args '{"method":"get","host":"http://x","uri":"/","follow_redirects":false}'
    has_arg -L; assert_eq "1" "$?" "nor with follow_redirects false"
    req_build_curl_args '{"method":"get","host":"http://x","uri":"/","follow_redirects":true}'
    has_arg -L && has_arg --max-redirs; assert_eq "0" "$?" "follow_redirects true adds -L and a limit"
    assert_eq "10" "$(arg_after --max-redirs)" "of 10 redirects by default"
    REQ_CONFIG=([max_redirects]=3); req_build_curl_args '{"method":"get","host":"http://x","uri":"/","follow_redirects":true}'
    assert_eq "3" "$(arg_after --max-redirs)" "the max_redirects setting changes the limit"
    REQ_CONFIG=([max_redirects]=0); req_build_curl_args '{"method":"get","host":"http://x","uri":"/","follow_redirects":true}'
    assert_eq "0" "$(arg_after --max-redirs)" "0 is passed on as well"
    REQ_CONFIG=()

    req_build_curl_args '{"method":"get","host":"https://x","uri":"/"}'
    has_arg -k; assert_eq "1" "$?" "the certificate is checked by default"
    req_build_curl_args '{"method":"get","host":"https://x","uri":"/","insecure":true}'
    has_arg -k; assert_eq "0" "$?" "insecure true adds -k"
    req_build_curl_args '{"method":"get","host":"https://x","uri":"/","insecure":false}'
    has_arg -k; assert_eq "1" "$?" "insecure false does not"

    printf 'content' >"$TMP/up one;b.txt"
    REQ_REQUEST_DIR=$TMP req_build_curl_args '{"method":"post","host":"http://x","uri":"/","parameters":{"note":"@x","n":2},"files":{"doc":"up one;b.txt"}}'
    has_arg --form-string && has_arg "note=@x" && has_arg "n=2"; assert_eq "0" "$?" "with files the parameters are text fields (--form-string)"
    has_arg -F && has_arg "doc=@\"$TMP/up one;b.txt\""; assert_eq "0" "$?" "each file is -F field=@\"path\", relative to the request's folder"
    has_arg --data-urlencode || has_arg --data-binary; assert_eq "1" "$?" "and there is no urlencoded body"
    assert_eq "" "$REQ_BODY" "nor stdin"
    REQ_REQUEST_DIR="" req_build_curl_args "{\"method\":\"put\",\"host\":\"http://x\",\"uri\":\"/\",\"files\":{\"doc\":\"$TMP/up one;b.txt\"}}"
    has_arg "doc=@\"$TMP/up one;b.txt\""; assert_eq "0" "$?" "an absolute path is used as it is"
    REQ_REQUEST_DIR=$TMP req_build_curl_args '{"method":"post","host":"http://x","uri":"/","files":{"doc":"nope.txt"}}' 2>/dev/null
    assert_eq "1" "$?" "a file that does not exist stops the request"
    assert_contains 'file "'"$TMP"'/nope.txt" (field "doc") does not exist' "$(REQ_REQUEST_DIR=$TMP req_build_curl_args '{"method":"post","host":"http://x","uri":"/","files":{"doc":"nope.txt"}}' 2>&1)" "naming the path and the field"
    REQ_REQUEST_DIR=$TMP req_build_curl_args '{"method":"get","host":"http://x","uri":"/","files":{"doc":"nope.txt"}}'
    assert_eq "0" "$?" "a GET ignores files, like parameters"
    REQ_REQUEST_DIR=""

    local m
    for m in GET DELETE; do
        req_build_curl_args "{\"method\":\"$m\",\"host\":\"http://x\",\"uri\":\"/\",\"parameters\":{\"a\":1},\"headers\":{\"Content-Type\":\"application/json\"}}"
        has_arg --data-urlencode || has_arg --data-binary; assert_eq "1" "$?" "$m sends no body"
        assert_eq "" "$REQ_BODY" "$m has no body on stdin"
    done

    req_build_curl_args '{"method":"PATCH","host":"http://x","uri":"/","parameters":{"a":"@/etc/passwd"}}'
    has_arg -X && has_arg PATCH && has_arg "a=@/etc/passwd"; assert_eq "0" "$?" "PATCH; a value with @ stays literal"

    req_build_curl_args '{"method":"POST","host":"http://x","uri":"/","headers":{"content-type":"application/json"},"parameters":{"a":1,"b":"x"}}'
    has_arg --data-urlencode && has_arg "a=1" && has_arg "b=x"
    assert_eq "0" "$?" "parameters is a form even with a JSON Content-Type"
    assert_eq "" "$REQ_BODY" "and does not use stdin"

    req_build_curl_args '{"method":"PUT","host":"http://x","uri":"/","parameters":{"a":1,"b":"x y"}}'
    has_arg --data-urlencode && has_arg "a=1" && has_arg "b=x y"
    assert_eq "0" "$?" "parameters becomes a form"
    assert_eq "" "$REQ_BODY" "a form does not use stdin"

    # raw_data: object, list or string; wins over parameters.
    req_build_curl_args '{"method":"POST","host":"http://x","uri":"/","raw_data":{"a":[1,2],"b":"x"},"parameters":{"p":1}}'
    assert_eq '{"a":[1,2],"b":"x"}' "$REQ_BODY" "an object raw_data is the body, as compact JSON"
    has_arg --data-binary && has_arg "Content-Type: application/json"; assert_eq "0" "$?" "JSON without a Content-Type is sent as application/json"
    has_arg --data-urlencode; assert_eq "1" "$?" "raw_data takes precedence over parameters"
    req_build_curl_args '{"method":"PUT","host":"http://x","uri":"/","raw_data":[1,{"a":2}]}'
    assert_eq '[1,{"a":2}]' "$REQ_BODY" "a list raw_data is the body"
    req_build_curl_args '{"method":"POST","host":"http://x","uri":"/","headers":{"content-type":"application/vnd.api+json"},"raw_data":{"a":1}}'
    has_arg "Content-Type: application/json"; assert_eq "1" "$?" "an existing Content-Type is kept (no extra header)"
    req_build_curl_args '{"method":"PATCH","host":"http://x","uri":"/","raw_data":"line 1\nline 2\n"}'
    assert_eq $'line 1\nline 2\n' "$REQ_BODY" "a string raw_data is sent as it is"
    has_arg "Content-Type:" && ! has_arg "Content-Type: application/json"; assert_eq "0" "$?" "free text gets no automatic Content-Type"
    req_build_curl_args '{"method":"POST","host":"http://x","uri":"/","headers":{"Content-Type":"text/plain"},"raw_data":"hi"}'
    has_arg "Content-Type:"; assert_eq "1" "$?" "free text with its own Content-Type adds nothing"
    req_build_curl_args '{"method":"POST","host":"http://x","uri":"/","raw_data":"","parameters":{"p":"1"}}'
    has_arg --data-urlencode && has_arg "p=1"; assert_eq "0" "$?" "an empty raw_data falls back to parameters"
    req_build_curl_args '{"method":"GET","host":"http://x","uri":"/","raw_data":{"a":1}}'
    has_arg --data-binary; assert_eq "1" "$?" "GET sends no raw_data"
}

test_timing() {
    echo "http: timing stages"
    assert_eq $'DNS\t10\nTCP\t20\nTLS\t30\nWait\t100\nDownload\t40\nTotal\t200' \
        "$(req_timing_stages 0.010 0.030 0.060 0.060 0.160 0.200)" "stages of a secure connection"
    assert_eq $'DNS\t5\nTCP\t5\nWait\t90\nDownload\t10\nTotal\t110' \
        "$(req_timing_stages 0.005 0.010 0.000 0.010 0.100 0.110)" "no TLS over http"
    assert_eq $'DNS\t0\nTCP\t0\nWait\t0\nDownload\t0\nTotal\t0' \
        "$(req_timing_stages 0 0 0 0 0 0)" "all zero"
}

test_body_format() {
    echo "http: how a body is formatted"
    req_body_format application/json '{"a":1}' 0; assert_eq "0" "$?" "JSON is formatted: status 0"
    assert_eq $'{\n  "a": 1\n}' "$REQ_BODY_TEXT" "and indented"
    req_body_format application/json '{"a":1}' 1; assert_eq "0" "$?" "with colors, the same status"
    assert_contains $'\033[' "$REQ_BODY_TEXT" "and jq's colors in the text"
    req_body_format application/json '{"a":1}' 0
    assert_not_contains $'\033' "$REQ_BODY_TEXT" "no colors when they are not asked for"
    req_body_format application/vnd.api+json '[1]' 0; assert_eq "0" "$?" "a Content-Type that only has json in it counts"
    req_body_format 'Application/JSON; charset=utf-8' '[1]' 0; assert_eq "0" "$?" "whatever the case and the parameters"
    req_body_format application/json '{broken_test_body' 0; assert_eq "1" "$?" "a JSON Content-Type with a body jq cannot read: status 1"
    assert_eq "{broken_test_body" "$REQ_BODY_TEXT" "and the body as it came"
    req_body_format text/plain '{"a":1}' 0; assert_eq "1" "$?" "JSON in a text Content-Type is not formatted"
    assert_eq '{"a":1}' "$REQ_BODY_TEXT" "it comes as it is"
    req_body_format text/html '<h1>x</h1>' 1; assert_eq "<h1>x</h1>" "$REQ_BODY_TEXT" "HTML as it came, colors or not"
    req_body_format application/json '' 0; assert_eq "1" "$?" "an empty body is not JSON"
    assert_eq "" "$REQ_BODY_TEXT" "and stays empty"
}

# pager_run - runs the view the way the menu does (check, then view) with the recording stand-ins.
pager_run() {
    rm -f "$REQ_TEST_PAGER_ARGS" "$REQ_TEST_PAGER_LESS" "$REQ_TEST_PAGER_IN"
    req_result_check && req_result_view
}

test_result_view() {
    echo "http: the last response in a pager"
    local stub=$TMP/pager_stub out old_path=$PATH
    mkdir -p "$stub"
    # A less and a pager made up for the tests: they only record what they got (arguments, LESS and
    # stdin), so nothing here waits for a key.
    cat >"$stub/less" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" >"$REQ_TEST_PAGER_ARGS"
printf '%s' "${LESS-unset}" >"$REQ_TEST_PAGER_LESS"
cat >"$REQ_TEST_PAGER_IN"
exit "${REQ_TEST_PAGER_EXIT:-0}"
EOF
    chmod +x "$stub/less"; cp "$stub/less" "$stub/custom_pager_test"
    export REQ_TEST_PAGER_ARGS=$TMP/pager_args REQ_TEST_PAGER_LESS=$TMP/pager_less REQ_TEST_PAGER_IN=$TMP/pager_in
    unset PAGER
    PATH=$stub:$PATH

    REQ_RESULT=""; out=$(req_result_check 2>&1); assert_eq "1" "$?" "no request yet: nothing to view"
    assert_contains "run a request first" "$out" "and it says what to do"
    REQ_RESULT=failed; out=$(req_result_check 2>&1); assert_eq "1" "$?" "the last request got no response: nothing to view"
    assert_contains "the last request got none" "$out" "and it says why"

    REQ_RESULT=ok; REQ_RESP_CTYPE=application/json; REQ_RESP_BODY='{"a":1}'
    REQ_COLORS=1; LESS='-F -X'; export LESS
    pager_run; assert_eq "0" "$?" "JSON with colors on: the pager runs"
    assert_eq "-R" "$(<"$REQ_TEST_PAGER_ARGS")" "default pager: less -R, to carry the colors"
    assert_eq "" "$(<"$REQ_TEST_PAGER_LESS")" "with the LESS of the user emptied, so -F and -X cannot get in the way"
    assert_contains $'\033[' "$(<"$REQ_TEST_PAGER_IN")" "and the text has the colors of jq"
    assert_contains '"a"' "$(<"$REQ_TEST_PAGER_IN")" "and the indented JSON"
    unset LESS

    REQ_COLORS=0
    pager_run; assert_eq "" "$(<"$REQ_TEST_PAGER_ARGS")" "without colors there is no -R"
    assert_eq $'{\n  "a": 1\n}' "$(<"$REQ_TEST_PAGER_IN")" "and the JSON is only indented"

    REQ_COLORS=1; REQ_RESP_CTYPE=text/plain; REQ_RESP_BODY=$'plain \033[31mred\033[0m text'
    pager_run; assert_eq "" "$(<"$REQ_TEST_PAGER_ARGS")" "a body that is not JSON never gets -R: a control character is shown, not obeyed"
    assert_eq "$REQ_RESP_BODY" "$(<"$REQ_TEST_PAGER_IN")" "and it comes as it came"
    REQ_RESP_CTYPE=application/json; REQ_RESP_BODY='{broken_test_body'
    pager_run; assert_eq "" "$(<"$REQ_TEST_PAGER_ARGS")" "so does a JSON Content-Type with a body jq cannot read"
    assert_eq "{broken_test_body" "$(<"$REQ_TEST_PAGER_IN")" "as it came"
    REQ_RESP_BODY=''
    pager_run; assert_eq "(no body)" "$(<"$REQ_TEST_PAGER_IN")" "an empty body says so"

    REQ_RESP_CTYPE=application/json; REQ_RESP_BODY='{"a":1}'
    PAGER="custom_pager_test --flag_made_up_for_the_test"
    pager_run; assert_eq "0" "$?" "PAGER set: that pager runs, with its arguments"
    assert_eq "--flag_made_up_for_the_test" "$(<"$REQ_TEST_PAGER_ARGS")" "(through sh -c)"
    assert_not_contains $'\033' "$(<"$REQ_TEST_PAGER_IN")" "it gets the text without colors, so any pager shows it right"
    PAGER=no_such_pager_made_up_for_the_test
    out=$(req_result_check 2>&1); assert_eq "1" "$?" "PAGER names something that does not exist: it fails"
    assert_contains "the pager PAGER=no_such_pager_made_up_for_the_test was not found" "$out" "and says which"
    unset PAGER

    out=$(PATH=$TMP/dir_without_a_pager_test req_result_check 2>&1); assert_eq "1" "$?" "no PAGER and no less: it fails"
    assert_contains "install less or set PAGER" "$out" "and says how to fix it"

    REQ_TEST_PAGER_EXIT=3 pager_run 2>"$TMP/pager_err"; assert_eq "1" "$?" "a pager that fails: status 1"
    assert_contains "the pager failed (exit code 3)" "$(<"$TMP/pager_err")" "with a warning that has its exit code"
    REQ_TEST_PAGER_EXIT=130 pager_run; assert_eq "0" "$?" "a pager stopped with Ctrl-C (130) is not a failure"

    PATH=$old_path; REQ_COLORS=0; REQ_RESULT=""; REQ_RESP_CTYPE=""; REQ_RESP_BODY=""
}

test_result_state() {
    echo "http: REQ_RESULT after a request"
    if ! start_server; then
        echo "  skip python3 unavailable or the server did not start"
        return
    fi
    local f=$TMP/result-state-test.get.json
    printf '{"name":"result-state-test","method":"GET","host":"http://127.0.0.1:%s","uri":"/x"}\n' "$PORT" >"$f"
    REQ_RESULT=""
    req_run_request "$f" >/dev/null 2>&1; assert_eq "ok" "$REQ_RESULT" "a response: ok"
    printf '{"name":"result-state-test","method":"GET","host":"http://127.0.0.1:1","uri":"/x"}\n' >"$f"
    req_run_request "$f" >/dev/null 2>&1; assert_eq "failed" "$REQ_RESULT" "no response (nothing listens): failed"
    printf '{"name":"result-state-test","method":"GET","host":"http://127.0.0.1:%s","uri":"/x","bad_field_made_up_for_the_test":1}\n' "$PORT" >"$f"
    req_run_request "$f" >/dev/null 2>&1; assert_eq "failed" "$REQ_RESULT" "a request that is not sent leaves it as it was"
    REQ_RESULT=""
}

test_print() {
    echo "http: display"
    local out
    out=$(req_print_body application/json '{"a":1}'); assert_eq $'{\n  "a": 1\n}' "$out" "indented JSON"
    out=$(req_print_body text/plain 'hello'); assert_eq "hello" "$out" "raw text"
    out=$(req_print_body text/html '<h1>x</h1>'); assert_eq "<h1>x</h1>" "$out" "raw HTML"
    out=$(req_print_body application/json '{broken'); assert_eq "{broken" "$out" "invalid JSON comes out raw"
    out=$(req_print_body text/plain ''); assert_eq "(no body)" "$out" "empty body"
    out=$(COLUMNS=10 req_rule '='); assert_eq "==========" "$out" "line as wide as the terminal"
    out=$(COLUMNS=5 req_rule -); assert_eq "-----" "$out" "line with another character"

    REQ_RESP_TIMES=(0.010 0.030 0 0.030 0.130 0.150)
    out=$(LC_ALL=C req_print_profile)
    assert_contains "DNS" "$out" "profile lists DNS"
    assert_contains "Wait" "$out" "profile lists the wait"
    assert_contains "150 ms" "$out" "profile shows the total"
    [[ $out != *TLS* ]]; assert_eq "0" "$?" "profile omits TLS over http"
    assert_contains "#" "$out" "ASCII bar outside UTF-8"

    REQ_CONFIG=([time_stats]=no)
    out=$(LC_ALL=C req_print_profile)
    assert_contains "Timing" "$out" "time_stats=no keeps the title"
    assert_contains "150 ms" "$out" "and the total line"
    [[ $out != *DNS* && $out != *Wait* && $out != *"#"* ]]; assert_eq "0" "$?" "but drops the stages and their bars"
    REQ_CONFIG=([time_stat_total]=no)
    out=$(LC_ALL=C req_print_profile)
    assert_contains "Wait" "$out" "time_stat_total=no keeps the stages"
    [[ $out != *Total* && $out != *"150 ms"* ]]; assert_eq "0" "$?" "but drops the total line"
    REQ_CONFIG=([time_stats]=no [time_stat_total]=no)
    out=$(LC_ALL=C req_print_profile)
    assert_eq "" "$out" "with both off nothing is printed"
    REQ_CONFIG=()
    out=$(LC_ALL=C req_print_profile)
    assert_contains "Total" "$out" "by default everything is shown"
}

test_headers() {
    echo "http: response headers"
    local crlf=$'\r\n'
    req_split_headers "HTTP/1.1 200 OK${crlf}Content-Type: text/plain${crlf}X-A: 1: 2${crlf}${crlf}hello"
    assert_eq "HTTP/1.1 200 OK" "$REQ_RESP_STATUSLINE" "the status line"
    assert_eq $'Content-Type: text/plain\nX-A: 1: 2' "$(printf '%s\n' "${REQ_RESP_HEADERS[@]}")" "the headers, without the carriage returns"
    assert_eq "hello" "$REQ_RESP_BODY" "the rest is the body"
    req_split_headers "HTTP/2 204${crlf}x-b: y${crlf}${crlf}"
    assert_eq "HTTP/2 204" "$REQ_RESP_STATUSLINE" "HTTP/2 works too"
    assert_eq "" "$REQ_RESP_BODY" "no body stays empty"
    req_split_headers "HTTP/1.1 100 Continue${crlf}${crlf}HTTP/1.1 201 Created${crlf}Location: /x${crlf}${crlf}{\"a\":1}"
    assert_eq "HTTP/1.1 201 Created" "$REQ_RESP_STATUSLINE" "an interim 100 block is skipped"
    assert_eq "Location: /x" "${REQ_RESP_HEADERS[*]}" "and its headers dropped"
    assert_eq '{"a":1}' "$REQ_RESP_BODY" "leaving the body"
    req_split_headers "HTTP/1.1 200 OK${crlf}${crlf}HTTP/1.1 is a body"
    assert_eq "HTTP/1.1 is a body" "$REQ_RESP_BODY" "a body that looks like a status line is kept"
    assert_eq "0" "${#REQ_RESP_HEADERS[@]}" "a response without headers has none"
    req_split_headers "just text"
    assert_eq "" "$REQ_RESP_STATUSLINE" "text without a header block has no status line"
    assert_eq "just text" "$REQ_RESP_BODY" "and is all body"
    REQ_P_FOLLOW=true
    req_split_headers "HTTP/1.1 301 Moved${crlf}Location: /b${crlf}${crlf}HTTP/1.1 200 OK${crlf}X-Final: 1${crlf}${crlf}end"
    assert_eq "HTTP/1.1 200 OK" "$REQ_RESP_STATUSLINE" "with follow_redirects the last hop's status line counts"
    assert_eq "X-Final: 1" "${REQ_RESP_HEADERS[*]}" "and its headers"
    assert_eq "end" "$REQ_RESP_BODY" "and its body"
    REQ_P_FOLLOW=false
    req_split_headers "HTTP/1.1 301 Moved${crlf}Location: /b${crlf}${crlf}HTTP/1.1 200 OK${crlf}${crlf}end"
    assert_eq "HTTP/1.1 301 Moved" "$REQ_RESP_STATUSLINE" "without it the 301 is the response"
    REQ_VERBOSE=1; REQ_RESP_STATUSLINE="HTTP/1.1 200 OK"; REQ_RESP_HEADERS=("A: 1" "B: 2")
    assert_eq $'<< HTTP/1.1 200 OK\n<< A: 1\n<< B: 2' "$(NO_COLOR=1 req_verbose_response)" "verbose on: the status line and each header get <<"
    assert_eq "4" "$(req_verbose_response | wc -l | tr -d ' ')" "followed by one blank line"
    REQ_VERBOSE=0
    assert_eq "" "$(req_verbose_response)" "verbose off: nothing"
}

start_server() {
    command -v python3 >/dev/null 2>&1 || return 1
    python3 -I "$ROOT/tests/mock_server.py" >"$TMP/port" 2>/dev/null &
    SERVER_PID=$!
    for _ in {1..50}; do
        [[ -s $TMP/port ]] && { PORT=$(<"$TMP/port"); return 0; }
        sleep 0.1
    done
    return 1
}

test_execute() {
    echo "http: execution (local mock)"
    if ! start_server; then
        echo "  skip python3 unavailable or the server did not start"
        return
    fi
    local base=http://127.0.0.1:$PORT out

    req_execute "{\"method\":\"GET\",\"host\":\"$base\",\"uri\":\"/x\",\"query\":{\"q\":\"a b\"},\"headers\":{\"X-Test\":\"ola\"}}"
    assert_eq "0" "$?" "GET runs"
    assert_eq "200" "$REQ_RESP_STATUS" "status 200"
    assert_eq "application/json" "$REQ_RESP_CTYPE" "content-type"
    assert_eq "GET" "$(jq -r .method <<<"$REQ_RESP_BODY")" "method reached the server"
    assert_eq "a b" "$(jq -r '.query.q[0]' <<<"$REQ_RESP_BODY")" "querystring arrived decoded"
    assert_eq "ola" "$(jq -r .x_test <<<"$REQ_RESP_BODY")" "header arrived"
    assert_eq "6" "${#REQ_RESP_TIMES[@]}" "six timings captured"

    req_execute "{\"method\":\"POST\",\"host\":\"$base\",\"uri\":\"/p\",\"raw_data\":{\"a\":1}}"
    assert_eq '{"a":1}' "$(jq -r .body <<<"$REQ_RESP_BODY")" "POST with a JSON raw_data"
    assert_eq "application/json" "$(jq -r .content_type <<<"$REQ_RESP_BODY")" "the JSON content-type arrived"

    req_execute "{\"method\":\"POST\",\"host\":\"$base\",\"uri\":\"/p\",\"raw_data\":\"a=1&b\"}"
    assert_eq 'a=1&b' "$(jq -r .body <<<"$REQ_RESP_BODY")" "POST with a text raw_data"
    assert_eq "" "$(jq -r '.content_type // ""' <<<"$REQ_RESP_BODY")" "free text arrives without a content-type"

    req_execute "{\"method\":\"PUT\",\"host\":\"$base\",\"uri\":\"/p\",\"parameters\":{\"k\":\"v 1\"}}"
    # curl versions differ: a space comes out as %20 or +; both are valid.
    out=$(jq -r .body <<<"$REQ_RESP_BODY")
    [[ $out == "k=v%201" || $out == "k=v+1" ]]; assert_eq "0" "$?" "PUT with an url-encoded form"
    assert_contains "x-www-form-urlencoded" "$(jq -r .content_type <<<"$REQ_RESP_BODY")" "form content-type"

    req_execute "{\"method\":\"PATCH\",\"host\":\"$base\",\"uri\":\"/p\",\"parameters\":{\"f\":\"@/etc/hostname\"}}"
    assert_eq "PATCH" "$(jq -r .method <<<"$REQ_RESP_BODY")" "PATCH reaches the server"
    out=$(jq -r .body <<<"$REQ_RESP_BODY")
    [[ $out == f=%40* ]]; assert_eq "0" "$?" "@ in a value is sent literally, without reading a file"

    req_execute "{\"method\":\"DELETE\",\"host\":\"$base\",\"uri\":\"/d\",\"parameters\":{\"a\":1}}"
    assert_eq "DELETE" "$(jq -r .method <<<"$REQ_RESP_BODY")" "DELETE reaches the server"
    assert_eq "" "$(jq -r .body <<<"$REQ_RESP_BODY")" "DELETE sends no body"

    req_execute "{\"method\":\"DELETE\",\"host\":\"$base\",\"uri\":\"/status/404\"}"
    assert_eq "404" "$REQ_RESP_STATUS" "DELETE with status 404"

    req_execute "{\"method\":\"GET\",\"host\":\"$base\",\"uri\":\"/empty\"}"
    assert_eq "204" "$REQ_RESP_STATUS" "204"; assert_eq "" "$REQ_RESP_BODY" "no body"

    req_execute '{"method":"GET","host":"http://127.0.0.1:1","uri":"/"}' 2>/dev/null
    assert_eq "7" "$?" "connection refused returns curl's exit code"

    echo "http: req_run_request"
    req_request_write "$TMP" users GET "$base" /text >/dev/null
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/users.get.json" 2>&1)
    assert_eq "0" "$?" "run finishes successfully"
    assert_contains "GET $base/text" "$out" "shows method and url"
    assert_contains "HTTP 200" "$out" "shows the status"
    assert_contains "hello text" "$out" "shows the body"
    assert_contains "Timing" "$out" "shows the profile"
    assert_eq "====================" "$(tail -n 1 <<<"$out")" "ends with a separator"
    REQ_CONFIG=([time_stats]=no [time_stat_total]=no)
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/users.get.json" 2>&1)
    [[ $out != *Timing* ]]; assert_eq "0" "$?" "with both settings off the run shows no profile"
    assert_contains "hello text" "$out" "but still the response"
    REQ_CONFIG=()
    assert_eq "" "$(find "$TMP" -newer "$TMP/port" -type f ! -name 'users.get.json' ! -name 'port')" "no extra file written"

    # ${key} placeholders: the environment is REQ_ENV, "default" when it is not set.
    # shellcheck disable=SC2016  # the placeholders are single-quoted on purpose
    printf '{"name":"sub","method":"POST","host":"${base}","uri":"/echo","headers":{"X-Test":"${tok}"},"raw_data":{"who":"${tok}"}}\n' >"$TMP/sub.post.json"
    export DEFAULT_BASE=$base DEFAULT_TOK=s3cret
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/sub.post.json" 2>&1)
    assert_eq "0" "$?" "a request with placeholders runs"
    assert_contains "POST $base/echo" "$out" "the url shown is the substituted one"
    assert_contains '"x_test": "s3cret"' "$out" "the header the server received was substituted"
    assert_contains '{\"who\":\"s3cret\"}' "$out" "and so was the body the server received"
    unset DEFAULT_TOK
    out=$(NO_COLOR=1 req_run_request "$TMP/sub.post.json" 2>&1); assert_eq "1" "$?" "a missing key stops the request"
    assert_contains "no value for tok in environment \"default\"" "$out" "the error names the key and the environment"
    assert_contains "DEFAULT_TOK" "$out" "and the variable that would define it"
    [[ $out != *HTTP* ]]; assert_eq "0" "$?" "and nothing was sent"
    REQ_ENV=staging; export STAGING_BASE=$base STAGING_TOK=t2
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/sub.post.json" 2>&1)
    assert_contains '"x_test": "t2"' "$out" "REQ_ENV chooses the environment"
    unset REQ_ENV STAGING_BASE STAGING_TOK DEFAULT_BASE

    # The log: only when log=yes and a project is open; the request is written before it is sent.
    local lid=logproj logf=$TMP/cfgdir/projects/logproj/req.log
    mkdir -p "$TMP/cfgdir/projects/$lid"
    local saved_cfg=${REQ_CONFIG_DIR-}
    export REQ_CONFIG_DIR=$TMP/cfgdir
    export DEFAULT_BASE=$base DEFAULT_TOK=s3cret
    REQ_PROJECT_ID=$lid; REQ_CONFIG=([log]=yes)
    NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/sub.post.json" >/dev/null 2>&1
    assert_eq "2" "$(wc -l <"$logf" | tr -d ' ')" "log=yes: a run writes the request and the response"
    assert_contains "REQUEST file=sub.post.json env=default POST $base/echo | header: X-Test: s3cret" "$(<"$logf")" "with the substituted values"
    assert_contains 'body: {"who":"s3cret"}' "$(<"$logf")" "and the body"
    assert_contains " RESPONSE status=200 type=application/json" "$(sed -n 2p "$logf")" "on the next line, with the status and type"
    unset DEFAULT_TOK
    NO_COLOR=1 req_run_request "$TMP/sub.post.json" >/dev/null 2>&1
    assert_eq "2" "$(wc -l <"$logf" | tr -d ' ')" "a request stopped by a missing key is not logged"
    export DEFAULT_TOK=s3cret
    REQ_CONFIG=([log]=no)
    NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/sub.post.json" >/dev/null 2>&1
    assert_eq "2" "$(wc -l <"$logf" | tr -d ' ')" "log=no: nothing more is written"
    REQ_CONFIG=([log]=yes)
    printf '{"name":"down","method":"GET","host":"http://127.0.0.1:1","uri":"/x"}\n' >"$TMP/down.get.json"
    NO_COLOR=1 req_run_request "$TMP/down.get.json" >/dev/null 2>&1
    assert_eq "4" "$(wc -l <"$logf" | tr -d ' ')" "a request with no answer logs the request and the failure"
    assert_contains " ERROR no response (curl exit code 7)" "$(sed -n 4p "$logf")" "with curl's exit code"
    REQ_PROJECT_ID=""; REQ_CONFIG=()
    unset DEFAULT_BASE DEFAULT_TOK
    if [[ -n $saved_cfg ]]; then export REQ_CONFIG_DIR=$saved_cfg; else unset REQ_CONFIG_DIR; fi

    # Verbose: the data sent, with >> (T6.4).
    export DEFAULT_BASE=$base DEFAULT_TOK=s3cret
    # shellcheck disable=SC2016  # the placeholders are single-quoted on purpose
    printf '{"name":"form","method":"POST","host":"${base}","uri":"/echo","parameters":{"a":"1","b":"two words"}}\n' >"$TMP/form.post.json"
    # shellcheck disable=SC2016  # the placeholders are single-quoted on purpose
    printf '{"name":"multi","method":"PUT","host":"${base}","uri":"/echo","raw_data":"line one\\nline two"}\n' >"$TMP/multi.put.json"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/sub.post.json" 2>&1)
    [[ $out != *'>>'* ]]; assert_eq "0" "$?" "verbose off: nothing is marked with >>"
    REQ_VERBOSE=1
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/sub.post.json" 2>&1)
    assert_contains '>> {"who":"s3cret"}' "$out" "verbose on: raw_data is shown with its substituted values"
    assert_eq "POST $base/echo" "$(head -n 1 <<<"$out")" "after the method and url"
    assert_eq '>> {"who":"s3cret"}' "$(sed -n 2p <<<"$out")" "and before the response"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/form.post.json" 2>&1)
    assert_contains $'>> a=1\n>> b=two words' "$out" "parameters are shown one per line"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/multi.put.json" 2>&1)
    assert_contains $'>> line one\n>> line two' "$out" "each line of a multi-line body has its own >>"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/users.get.json" 2>&1)
    [[ $out != *'>>'* ]]; assert_eq "0" "$?" "a request without data shows none"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/form.post.json" 2>&1)
    assert_contains "<< HTTP/" "$out" "the status line of the response gets <<"
    assert_contains "<< Content-Type: application/json" "$out" "and so do its headers"
    assert_contains "HTTP 200" "$out" "the usual response display follows"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/users.get.json" 2>&1)
    assert_contains "<< HTTP/" "$out" "a request without data shows the response headers too"
    out=$(REQ_COLORS=1 COLUMNS=20 req_run_request "$TMP/form.post.json" 2>&1 | grep -c $'\033\[2m>>')
    assert_eq "2" "$out" "with colors every marker is dim"
    REQ_VERBOSE=0
    unset DEFAULT_BASE DEFAULT_TOK

    # Per-request timeout (T8.1): a 1.5 s answer against a 0.5 s limit, then against a 5 s one.
    printf '{"name":"slow","method":"GET","host":"%s","uri":"/sleep/1500","timeout":0.5}\n' "$base" >"$TMP/slow.get.json"
    out=$(NO_COLOR=1 req_run_request "$TMP/slow.get.json" 2>&1); assert_eq "1" "$?" "a request slower than its timeout fails"
    assert_contains "curl exit code 28" "$out" "with curl's timeout exit code"
    printf '{"name":"slow","method":"GET","host":"%s","uri":"/sleep/300","timeout":5}\n' "$base" >"$TMP/slow.get.json"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/slow.get.json" 2>&1); assert_eq "0" "$?" "a longer timeout lets it finish"
    assert_contains "slept" "$out" "and shows the response"

    # follow_redirects (T8.2)
    printf '{"name":"moved","method":"GET","host":"%s","uri":"/redirect"}\n' "$base" >"$TMP/moved.get.json"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/moved.get.json" 2>&1)
    assert_contains "HTTP 302" "$out" "a redirect is shown as it is by default"
    printf '{"name":"moved","method":"GET","host":"%s","uri":"/redirect","follow_redirects":true}\n' "$base" >"$TMP/moved.get.json"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/moved.get.json" 2>&1)
    assert_contains "HTTP 200" "$out" "with follow_redirects the final response is shown"
    assert_contains "hello text" "$out" "with its body"
    [[ $out != *moved* ]]; assert_eq "0" "$?" "and not the body of the redirect"
    REQ_CONFIG=([max_redirects]=0)
    printf '{"name":"moved","method":"GET","host":"%s","uri":"/redirect","follow_redirects":true}\n' "$base" >"$TMP/moved.get.json"
    out=$(NO_COLOR=1 req_run_request "$TMP/moved.get.json" 2>&1); assert_eq "1" "$?" "max_redirects=0: even one redirect is too many"
    assert_contains "curl exit code 47" "$out" "with curl's exit code"
    REQ_CONFIG=()
    printf '{"name":"loop","method":"GET","host":"%s","uri":"/loop","follow_redirects":true}\n' "$base" >"$TMP/loop.get.json"
    out=$(NO_COLOR=1 req_run_request "$TMP/loop.get.json" 2>&1); assert_eq "1" "$?" "an endless redirect stops"
    assert_contains "curl exit code 47" "$out" "at the limit, with curl's exit code"

    # insecure (T8.3): an https server with a self-signed certificate
    if command -v openssl >/dev/null 2>&1; then
        openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=127.0.0.1 \
            -keyout "$TMP/key.pem" -out "$TMP/cert.pem" >/dev/null 2>&1
        python3 -I "$ROOT/tests/mock_server.py" "$TMP/cert.pem" "$TMP/key.pem" >"$TMP/tlsport" 2>/dev/null &
        local tlspid=$! tls=""
        for _ in {1..50}; do [[ -s $TMP/tlsport ]] && { tls=$(<"$TMP/tlsport"); break; }; sleep 0.1; done
        printf '{"name":"tls","method":"GET","host":"https://127.0.0.1:%s","uri":"/text"}\n' "$tls" >"$TMP/tls.get.json"
        out=$(NO_COLOR=1 req_run_request "$TMP/tls.get.json" 2>&1); assert_eq "1" "$?" "a self-signed certificate is refused by default"
        assert_contains "curl exit code 60" "$out" "with curl's certificate error"
        printf '{"name":"tls","method":"GET","host":"https://127.0.0.1:%s","uri":"/text","insecure":true}\n' "$tls" >"$TMP/tls.get.json"
        out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/tls.get.json" 2>&1); assert_eq "0" "$?" "insecure accepts it"
        assert_contains "hello text" "$out" "and shows the response"
        kill "$tlspid" 2>/dev/null
    else
        echo "  skip openssl unavailable"
    fi

    # files (T8.5): a multipart upload read by the mock server
    printf 'hello file' >"$TMP/doc.txt"
    printf '{"name":"up","method":"POST","host":"%s","uri":"/echo","parameters":{"note":"@x"},"files":{"doc":"doc.txt"}}\n' "$base" >"$TMP/up.post.json"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/up.post.json" 2>&1); assert_eq "0" "$?" "a request with files runs"
    assert_contains 'multipart/form-data' "$out" "as a multipart form"
    assert_contains 'name=\"doc\"; filename=\"doc.txt\"' "$out" "the file field and its name arrive"
    assert_contains 'hello file' "$out" "with the content"
    assert_contains 'name=\"note\"' "$out" "the parameter is a field too"
    assert_contains '@x' "$out" "and an @ value is sent as text, never read as a file"
    REQ_VERBOSE=1
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/up.post.json" 2>&1)
    assert_contains $'>> note=@x\n>> doc=@doc.txt' "$out" "verbose shows the fields and the files"
    REQ_VERBOSE=0
    printf '{"name":"up","method":"POST","host":"%s","uri":"/echo","files":{"doc":"missing.txt"}}\n' "$base" >"$TMP/up.post.json"
    out=$(NO_COLOR=1 req_run_request "$TMP/up.post.json" 2>&1); assert_eq "1" "$?" "a missing file stops the run"
    assert_contains 'does not exist or cannot be read' "$out" "with the reason"
    [[ $out != *HTTP* ]]; assert_eq "0" "$?" "and nothing is sent"

    # nested query values (T8.6) reach the server as bracket names
    printf '{"name":"nq","method":"GET","host":"%s","uri":"/echo","query":{"f":{"a":"1"},"t":["x","y"]}}\n' "$base" >"$TMP/nq.get.json"
    out=$(NO_COLOR=1 COLUMNS=20 req_run_request "$TMP/nq.get.json" 2>&1)
    assert_contains '"f[a]": [' "$out" "the server decodes the object key f[a]"
    assert_contains '"t[]": [' "$out" "and the list name t[]"
    assert_contains '"y"' "$out" "with every item"

    printf '{"name":"noaddr","method":"GET"}\n' >"$TMP/noaddr.get.json"
    out=$(req_run_request "$TMP/noaddr.get.json" 2>&1); assert_eq "1" "$?" "a request without an address fails"
    assert_contains '"host"' "$out" "tells to set the host"
    assert_contains '"uri"' "$out" "and the uri"
    printf '{"name":"oldurl","method":"GET","url":"http://127.0.0.1:1/x"}\n' >"$TMP/oldurl.get.json"
    out=$(req_run_request "$TMP/oldurl.get.json" 2>&1); assert_eq "1" "$?" "a request with the old url is not sent"
    assert_contains 'field "url" was split into "host" and "uri"' "$out" "and the message says how to fix it"
    out=$(req_run_request "$TMP/missing.get.json" 2>&1); assert_eq "1" "$?" "a missing file fails"
}

test_url_check() {
    echo "http: usable and broken addresses"
    local u i
    # shellcheck disable=SC2016  # the ${key} placeholders are literal text here
    local -a good=(
        'http://example.com' 'https://example.com/a/b?x=1#f' 'HTTP://EXAMPLE.COM' 'http://user:pw@host:8080/x'
        'http://[::1]:8080/x' 'http://localhost:8080' 'localhost:8080/x' 'example.com/x'
        '${base}/users' '${scheme}://example.com/x' 'http://${host}/x' 'http://${host}:${port}/x'
    )
    for u in "${good[@]}"; do
        req_url_check "$u"; assert_eq "0" "$?" "accepted: $u"
    done

    local -a bad=(
        'http://exa mple.com' $'http://example.com/a\tb' $'http://exa\001mple.com' 'ftp://example.com'
        'file:///etc/passwd' 'http://' 'http:///path' 'https://:8080/x' 'http://user@/x' ' http://example.com'
    )
    local -a why=(
        'whitespace' 'whitespace' 'control characters' 'the scheme "ftp" is not http or https'
        'the scheme "file" is not http or https' 'no host' 'no host' 'no host' 'no host' 'whitespace'
    )
    for i in "${!bad[@]}"; do
        req_url_check "${bad[i]}"; assert_eq "1" "$?" "refused: ${bad[i]@Q}"
        assert_contains "${why[i]}" "$REQ_URL_PROBLEM" "with the reason: ${why[i]}"
    done
    req_url_check 'http://example.com'
    assert_eq "" "$REQ_URL_PROBLEM" "a good address leaves no reason behind"
}

test_run_bad_address() {
    echo "http: a broken address when a request runs"
    local f=$TMP/badaddr.get.json status
    printf '{"name":"badaddr","method":"GET","host":"http://","uri":"/"}\n' >"$f"

    REQ_NOTIFICATION_WARN=""; REQ_NOTIFICATION_WARN_MORE=0
    REQ_NOTIFICATION_ACTIVE=1
    req_run_request "$f" >/dev/null 2>&1; status=$?
    assert_eq "1" "$status" "the request is still sent, and curl fails"
    assert_contains "invalid address: there is no host after" "$REQ_NOTIFICATION_WARN" "in the menu the bar says why"
    assert_contains "sending it anyway" "$REQ_NOTIFICATION_WARN" "and that it goes on"

    REQ_NOTIFICATION_ACTIVE=0; REQ_NOTIFICATION_WARN=""; REQ_NOTIFICATION_WARN_MORE=0
    req_run_request "$f" >/dev/null 2>&1
    assert_eq "" "$REQ_NOTIFICATION_WARN" "req run, outside the menu, is unchanged"
}

# shellcheck disable=SC2016  # the placeholders in the single quotes are literal text, not expansions
test_address() {
    echo "http: host and uri"
    assert_eq "http://x/a" "$(req_build_url '{"host":"http://x","uri":"/a"}')" "the address is the host and the uri"
    assert_eq "http://x/a" "$(req_build_url '{"host":"http://x/","uri":"/a"}')" "one slash at the junction when both have it"
    assert_eq "http://x//a" "$(req_build_url '{"host":"http://x//","uri":"/a"}')" "only one is dropped, the rest is the user's"
    assert_eq "http:///a" "$(req_build_url '{"host":"http://","uri":"/a"}')" "the slashes of a scheme are not the host's: a host with only the scheme is not healed into one"
    assert_eq "http://x/v1/a" "$(req_build_url '{"host":"http://x/v1","uri":"/a"}')" "a base path in the host"
    assert_eq "http://x:8080/a/b" "$(req_build_url '{"host":"http://x:8080","uri":"/a/b"}')" "a port in the host"
    assert_eq 'http://x${p}' "$(req_build_url '{"host":"http://x","uri":"${p}"}')" "a placeholder uri is joined as it is (it is resolved before the request is built)"
    assert_eq "http://x/a?b=1&c=a%20b" "$(req_build_url '{"host":"http://x","uri":"/a","query":{"b":1,"c":"a b"}}')" "the query is appended to the address"
    assert_eq "http://x/a?z=9&b=1" "$(req_build_url '{"host":"http://x","uri":"/a?z=9","query":{"b":1}}')" "with & when the uri has a query already"
    local out; out=$(req_build_url '{"method":"GET"}' 2>&1); assert_eq "1" "$?" "a request with no address fails"
    assert_contains '"host" and "uri"' "$out" "and the error names the two fields"
    req_build_curl_args '{"method":"get","host":"http://x","uri":"/a","query":{"b":1}}'
    assert_eq "http://x/a?b=1" "$REQ_P_URL" "the prepared request carries the whole address"
    assert_eq "http://x/a?b=1" "${REQ_CURL_ARGS[${#REQ_CURL_ARGS[@]}-1]}" "and it is the last curl argument"
}

test_url
test_address
test_nested_query
test_args
test_timing
test_headers
test_body_format
test_result_view
test_result_state
test_print
test_execute
test_url_check
test_run_bad_address
test_summary
