#!/usr/bin/env bash
# Tests for lib/wizard.sh. Answers are fed through fd 3 (REQ_INPUT_FD).

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$ROOT/tests/helpers.sh"
source "$ROOT/lib/core.sh"
source "$ROOT/lib/ui.sh"
source "$ROOT/lib/store.sh"
source "$ROOT/lib/config.sh"
source "$ROOT/lib/wizard.sh"

REQ_INPUT_FD=3
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# run <function> <args...> - runs a wizard function with $IN as its answers (or at end of
# input when it is <EOF>); the
# combined output ends up in $OUT and the status in $STATUS.
run() {
    if [[ $IN == "<EOF>" ]]; then
        "$@" 3</dev/null >"$TMP/out" 2>&1
    else
        "$@" 3<<<"$IN" >"$TMP/out" 2>&1
    fi
    STATUS=$?
    OUT=$(<"$TMP/out")
}

# fake_editor <path> <sh commands> - an "editor" script that runs the commands on "$1".
fake_editor() { printf '#!/bin/sh\n%s\n' "$2" >"$1"; chmod +x "$1"; }

fresh() { D=$TMP/$1; rm -rf "$D"; mkdir -p "$D"; }

test_ask_name() {
    echo "wizard: asking for a name"
    IN=$'valid-name\n'; run req_ask_name ""
    assert_eq "0" "$STATUS" "a slug is accepted"
    assert_eq "valid-name" "$REQ_REPLY" "and left in REQ_REPLY"
    assert_contains "Name (a slug, e.g. list-users) - empty to cancel:" "$OUT" "the prompt gives list-users as the example by default"
    IN=$'staging-test\n'; run req_ask_name "" "Environment name" "staging"
    assert_contains "Environment name (a slug, e.g. staging) - empty to cancel:" "$OUT" "the caller says what it asks for and gives its own example"
    assert_eq "staging-test" "$REQ_REPLY" "and the answer is the same"
    IN=$'Bad Name\nsecond-try\n'; run req_ask_name ""
    assert_eq "second-try" "$REQ_REPLY" "an invalid name is asked again"
    assert_contains "invalid name" "$OUT" "with the reason"
    IN=$'\n'; run req_ask_name ""; assert_eq "1" "$STATUS" "an empty answer cancels"
    IN='<EOF>'; run req_ask_name ""; assert_eq "1" "$STATUS" "so does end of input"
}

test_pairs_and_presets() {
    echo "wizard: helpers"
    assert_eq '{"Content-Type":"application/json","Accept":"application/json"}' "$(req_preset_headers json)" "json preset"
    assert_eq '{"Content-Type":"text/plain","Accept":"text/plain"}' "$(req_preset_headers text)" "text preset"
    assert_eq '{"Content-Type":"text/html","Accept":"text/html"}' "$(req_preset_headers html)" "html preset"
    assert_eq '{}' "$(req_preset_headers none)" "no preset"

    IN=$'3\n'; run req_ask_preset
    assert_eq "0" "$STATUS" "preset by number"
    IN=$'3\n'; req_ask_preset 3<<<"$IN" >/dev/null; assert_eq '{"Content-Type":"text/html","Accept":"text/html"}' "$REQ_REPLY_JSON" "html chosen by number"
    req_ask_preset 3<<<$'x\nJSON\n' >/dev/null 2>&1; assert_eq '{"Content-Type":"application/json","Accept":"application/json"}' "$REQ_REPLY_JSON" "retries, then accepts a name"
    req_ask_preset 3<<<$'\n' >/dev/null; assert_eq '{}' "$REQ_REPLY_JSON" "Enter picks none"

    req_ask_pairs "Headers" '{"A":"1","B":"2"}' 3<<<$'C=3\n-A\nbad line\n=x\nD=   spaced value  \n\n' >"$TMP/out" 2>&1
    assert_eq '{"B":"2","C":"3","D":"spaced value"}' "$REQ_REPLY_JSON" "sets, removes and trims entries"
    assert_contains "expected key=value" "$(<"$TMP/out")" "reports a line without a separator"
    assert_contains "key cannot be empty" "$(<"$TMP/out")" "reports an empty key"
    assert_contains 'Headers: key=value per line' "$(<"$TMP/out")" "headers are asked for as key=value, like the others"
    req_ask_pairs "Query" '{}' 3<<<$'a=b=c\n\n' >/dev/null
    assert_eq '{"a":"b=c"}' "$REQ_REPLY_JSON" "splits at the first separator only"
    req_ask_pairs "Query" '{"x":"1"}' 3</dev/null >/dev/null
    assert_eq '{"x":"1"}' "$REQ_REPLY_JSON" "end of input keeps what exists"

    # shellcheck disable=SC2016  # a placeholder is literal text here
    local ph='${token}'
    req_ask_pairs "Headers" '{}' 3<<<"X-Token=Bearer $ph"$'\nAuthorization=Basic YWJj==\nReferer=http://a.b\n\n' >/dev/null
    assert_eq "{\"X-Token\":\"Bearer $ph\",\"Authorization\":\"Basic YWJj==\",\"Referer\":\"http://a.b\"}" "$REQ_REPLY_JSON" \
        "a header value keeps a placeholder, = and :"
    req_ask_pairs "Headers" '{}' 3<<<$'X-A: 1\n\n' >"$TMP/out" 2>&1
    assert_eq '{}' "$REQ_REPLY_JSON" "a key: value line sets nothing"
    assert_contains "expected key=value" "$(<"$TMP/out")" "and says which format is expected"
}

test_new() {
    echo "wizard: new request"
    fresh new
    IN=$'my-req\npost\nhttp://x\n/\n/a\nn\n'; run req_wizard_new "$D"
    assert_eq "0" "$STATUS" "creates a minimal request"
    assert_contains "Created $D/my-req.post.json" "$OUT" "reports the created file"
    assert_eq "0" "$(req_request_check "$D/my-req.post.json" 2>/dev/null; echo $?)" "the file is valid"
    assert_eq "POST" "$(req_request_get "$D/my-req.post.json" method)" "method normalized"
    assert_eq "$D/my-req.post.json" "$REQ_LAST_FILE" "REQ_LAST_FILE points to it"

    fresh full
    IN=$'full\nPOST\nhttp://x\n/\n/a\ny\nthe desc\n1\nX-A=1\n-Accept\n\npage=2\n\nn\nuser=ann\n\n'; run req_wizard_new "$D"
    assert_eq "0" "$STATUS" "creates a request with optional fields"
    f=$D/full.post.json
    assert_eq "the desc" "$(req_request_get "$f" description)" "description"
    assert_eq '{"Content-Type":"application/json","X-A":"1"}' "$(req_request_get "$f" headers)" "preset plus edits on the headers"
    assert_eq '{"page":"2"}' "$(req_request_get "$f" query)" "query"
    assert_eq '{"user":"ann"}' "$(req_request_get "$f" parameters)" "declining the editor asks for parameters"

    # With a format preset the body is offered in the editor instead of parameters.
    local bin=$TMP/newbin
    mkdir -p "$bin"
    # shellcheck disable=SC2016  # the editor script is run by sh, not expanded here
    fake_editor "$bin/json-ed" 'printf "{\"user\": \"ann\"}\n" >"$1"'
    fresh rawnew
    VISUAL=$bin/json-ed IN=$'rn\nPOST\nhttp://x\n/\ny\n\n1\n\n\ny\n'; export VISUAL; run req_wizard_new "$D"
    f=$D/rn.post.json
    assert_eq "0" "$STATUS" "creates a request with a raw body"
    assert_eq '{"user":"ann"}' "$(jq -c .raw_data "$f")" "the body typed in the editor is stored as raw_data"
    assert_eq '{}' "$(req_request_get "$f" parameters)" "and parameters are not asked for"
    [[ $OUT != *"Parameters:"* ]]; assert_eq "0" "$?" "no parameters prompt"
    assert_eq "0" "$(req_request_check "$f" 2>/dev/null; echo $?)" "the file is valid"

    # shellcheck disable=SC2016
    fake_editor "$bin/text-ed" 'printf "a plain body\n" >"$1"'
    fresh rawtext
    VISUAL=$bin/text-ed IN=$'rt\nPUT\nhttp://x\n/\ny\n\n2\n\n\n\n'; export VISUAL; run req_wizard_new "$D"
    assert_eq "a plain body" "$(jq -r .raw_data "$D/rt.put.json")" "text preset stores the body as text without questions"
    [[ $OUT != *"Not a JSON"* ]]; assert_eq "0" "$?" "no JSON question with the text preset"

    fresh rawempty
    # shellcheck disable=SC2016
    fake_editor "$bin/empty-ed" ': >"$1"'
    VISUAL=$bin/empty-ed IN=$'re\nPOST\nhttp://x\n/\ny\n\n1\n\n\ny\n'; export VISUAL; run req_wizard_new "$D"
    assert_eq "null" "$(jq -c .raw_data "$D/re.post.json")" "an emptied editor stores no raw_data"

    fresh nopreset
    VISUAL=$bin/json-ed IN=$'np\nPOST\nhttp://x\n/\ny\n\n4\n\n\nk=v\n\n'; export VISUAL; run req_wizard_new "$D"
    assert_eq '{"k":"v"}' "$(req_request_get "$D/np.post.json" parameters)" "without a preset the parameters are asked as before"
    assert_eq "null" "$(jq -c .raw_data "$D/np.post.json")" "and there is no raw_data"
    unset VISUAL

    fresh get
    IN=$'g\nGET\nhttp://x\n/\ny\n\n4\n\n\n'; run req_wizard_new "$D"
    [[ $OUT != *"Parameters:"* ]]; assert_eq "0" "$?" "GET does not ask for parameters"
    assert_eq "0" "$STATUS" "GET with optional fields"

    fresh addr
    REQ_LAST_HOST=""
    IN=$'sp\nGET\nhttp://x:8080/v1\n/users?a=1\nn\n'; run req_wizard_new "$D"
    assert_eq "0" "$STATUS" "the host and the uri are asked apart"
    assert_contains "Host (e.g. https://api.example.com):" "$OUT" "the host first"
    assert_contains "URI (the path, e.g. /users):" "$OUT" "then the uri"
    assert_eq "http://x:8080/v1" "$(req_request_get "$D/sp.get.json" host)" "the host is written as typed"
    assert_eq "/users?a=1" "$(req_request_get "$D/sp.get.json" uri)" "and the uri"
    assert_eq "" "$(req_request_get "$D/sp.get.json" url)" "with no url field"
    assert_eq "http://x:8080/v1" "$REQ_LAST_HOST" "the host is kept for the next request of the session"

    IN=$'nx\nGET\n\n/two\nn\n'; run req_wizard_new "$D"
    assert_contains "[http://x:8080/v1]" "$OUT" "the next one offers it"
    assert_eq "http://x:8080/v1|/two" "$(req_request_get "$D/nx.get.json" host)|$(req_request_get "$D/nx.get.json" uri)" "and Enter takes it"
    IN=$'ny\nGET\nhttp://other\n/three\nn\n'; run req_wizard_new "$D"
    assert_eq "http://other" "$REQ_LAST_HOST" "a new host replaces it"
    IN=$'nq\nGET\nhttp://never\n'; run req_wizard_new "$D"
    assert_eq "1" "$STATUS" "end of input at the uri cancels"
    assert_eq "http://other" "$REQ_LAST_HOST" "and a request that was not created does not change the last host"
    [[ ! -e $D/nq.get.json ]]; assert_eq "0" "$?" "nothing was written"

    fresh retry
    REQ_LAST_HOST=""
    IN=$'Bad Name\nok-name\nnope\nget\n\nhttp://x\nusers\n/users\nn\n'; run req_wizard_new "$D"
    assert_eq "0" "$STATUS" "retries invalid answers"
    assert_contains "invalid name" "$OUT" "explains the invalid name"
    assert_contains "invalid method: nope" "$OUT" "explains the invalid method"
    assert_contains "the host is required" "$OUT" "explains the missing host"
    assert_contains 'the uri must start with "/"' "$OUT" "and a uri without the slash"
    [[ -f $D/ok-name.get.json ]]; assert_eq "0" "$?" "creates it with the corrected answers"

    IN=$'ok-name\nGET\n'; run req_wizard_new "$D"
    assert_eq "1" "$STATUS" "refuses to overwrite"
    assert_contains "already exists" "$OUT" "says why"

    fresh cancel
    IN=$'\n'; run req_wizard_new "$D"
    assert_eq "1" "$STATUS" "an empty name cancels"
    assert_contains "Cancelled." "$OUT" "says it was cancelled"
    IN='<EOF>'; run req_wizard_new "$D"; assert_eq "1" "$STATUS" "end of input cancels"
    assert_eq "" "$(ls -A "$D")" "nothing was created"

    fresh badheader
    IN=$'bh\nGET\nhttp://x\n/\ny\n\n4\nBad Name=1\n\n\n'; run req_wizard_new "$D"
    assert_eq "1" "$STATUS" "an invalid header is rejected on write"
    assert_contains "invalid name" "$OUT" "explains the invalid header"
    assert_eq "" "$(ls -A "$D")" "nothing is written then"

    fresh headerph
    IN=$'hp\nGET\nhttp://x\n/\ny\n\n4\nX-Token=Bearer ${token}\nAccept=a/b:c=d\n\n\n'; run req_wizard_new "$D"
    assert_eq "0" "$STATUS" "headers typed as key=value are accepted"
    # shellcheck disable=SC2016  # a placeholder is literal text here
    assert_eq '{"X-Token":"Bearer ${token}","Accept":"a/b:c=d"}' "$(req_request_get "$D/hp.get.json" headers)" \
        "a header value keeps its placeholder, = and :"

    fresh headerold
    IN=$'ho\nGET\nhttp://x\n/\ny\n\n4\nX-Token: abc\n\n\n'; run req_wizard_new "$D"
    assert_contains "expected key=value" "$OUT" "a key: value header line is refused with the format"
    assert_eq "0" "$STATUS" "and the request is still made, without that header"
    assert_eq '{}' "$(req_request_get "$D/ho.get.json" headers)" "nothing of the refused line is stored"
}

test_edit() {
    echo "wizard: edit request"
    fresh edit
    req_request_write "$D" base GET http://x / '{"description":"old","headers":{"A":"1"}}' >/dev/null
    f=$D/base.get.json
    before=$(<"$f")

    IN=$'q\n'; run req_wizard_edit "$f"
    assert_eq "1" "$STATUS" "q cancels"
    assert_eq "$before" "$(<"$f")" "cancelling leaves the file untouched"
    assert_contains "1) name         base" "$OUT" "shows the fields"
    assert_contains "3) host         http://x" "$OUT" "the host is a field of its own"
    assert_contains "4) uri          /" "$OUT" "and so is the uri"
    assert_contains "6) headers      1 entry" "$OUT" "shows entry counts"
    assert_contains "Field to edit (1-9), s to save, q to cancel" "$OUT" "the prompt says how many fields there are"

    IN=$'10\nq\n'; run req_wizard_edit "$f"
    assert_contains "choose 1-9, s or q" "$OUT" "an invalid choice is explained"

    local o=$TMP/oldurl before
    mkdir -p "$o"
    printf '{"name":"old","method":"GET","url":"https://z.example.com/a/b?c=1","description":"d"}\n' >"$o/old.get.json"
    before=$(<"$o/old.get.json")
    IN=$'s\n'; run req_wizard_edit "$o/old.get.json"
    assert_eq "1" "$STATUS" "a request with the old url is not opened"
    assert_contains "cannot edit an invalid request, fix the file first: $o/old.get.json" "$OUT" "and the message says where it is"
    assert_eq "$before" "$(<"$o/old.get.json")" "the file is not changed"

    IN=$'1\nnew-name\n2\nput\n3\nhttp://y\n4\n/z\n5\nhello\n6\nX-B=2\n-A\n\n7\nq=1\n\n8\nk=v\n\ns\n'; run req_wizard_edit "$f"
    assert_eq "0" "$STATUS" "edits and saves"
    n=$D/new-name.put.json
    [[ -f $n && ! -e $f ]]; assert_eq "0" "$?" "renaming moves the file"
    assert_eq "$n" "$REQ_LAST_FILE" "REQ_LAST_FILE points to the new file"
    assert_eq "new-name" "$(req_request_get "$n" name)" "name"
    assert_eq "PUT" "$(req_request_get "$n" method)" "method"
    assert_eq "http://y" "$(req_request_get "$n" host)" "the host"
    assert_eq "/z" "$(req_request_get "$n" uri)" "and the uri, each edited on its own"
    assert_eq "http://y" "$REQ_LAST_HOST" "the host of the saved request is the next default of :n"
    assert_eq "hello" "$(req_request_get "$n" description)" "description"
    assert_eq '{"X-B":"2"}' "$(req_request_get "$n" headers)" "headers"
    assert_eq '{"q":"1"}' "$(req_request_get "$n" query)" "query"
    assert_eq '{"k":"v"}' "$(req_request_get "$n" parameters)" "parameters"
    assert_eq "0" "$(req_request_check "$n" 2>/dev/null; echo $?)" "the edited file is valid"

    # Field 6 takes key=value like fields 7 and 8, and keeps the headers it is not told to change.
    IN=$'6\nX-Token=Bearer ${token}\n\ns\n'; run req_wizard_edit "$n"
    assert_eq "0" "$STATUS" "editing the headers with a placeholder saves"
    # shellcheck disable=SC2016  # a placeholder is literal text here
    assert_eq '{"X-B":"2","X-Token":"Bearer ${token}"}' "$(req_request_get "$n" headers)" "the new header joins the old one"
    IN=$'6\nX-C: 3\n\nq\n'; run req_wizard_edit "$n"
    assert_contains "expected key=value" "$OUT" "a key: value line is refused when editing too"
    assert_eq "2" "$(req_request_get "$n" headers | jq length)" "and the headers stay as they were"

    IN=$'5\n-\ns\n'; run req_wizard_edit "$n"
    assert_eq "" "$(req_request_get "$n" description)" "- clears the description"

    # the host and the uri are edited apart: each keeps the other, and Enter keeps the one that is asked
    REQ_LAST_HOST=""
    IN=$'3\nhttps://other.example.com/v2\ns\n'; run req_wizard_edit "$n"
    assert_eq "https://other.example.com/v2|/z" "$(req_request_get "$n" host)|$(req_request_get "$n" uri)" "the host changed alone leaves the uri"
    assert_contains "[http://y]" "$OUT" "the prompt offers the current host"
    assert_eq "https://other.example.com/v2" "$REQ_LAST_HOST" "and saving sets the last host"
    IN=$'4\n/orders/9?x=1\ns\n'; run req_wizard_edit "$n"
    assert_eq "https://other.example.com/v2|/orders/9?x=1" "$(req_request_get "$n" host)|$(req_request_get "$n" uri)" "the uri changed alone leaves the host"
    assert_contains "[/z]" "$OUT" "the prompt offers the current uri"
    IN=$'3\n\n4\n\ns\n'; run req_wizard_edit "$n"
    assert_eq "https://other.example.com/v2|/orders/9?x=1" "$(req_request_get "$n" host)|$(req_request_get "$n" uri)" "Enter keeps both"
    IN=$'4\nnoslash\n/fixed\ns\n'; run req_wizard_edit "$n"
    assert_contains 'the uri must start with "/"' "$OUT" "a uri without the slash is asked again in the editor too"
    assert_eq "/fixed" "$(req_request_get "$n" uri)" "and the corrected one is saved"
    REQ_LAST_HOST=""
    IN=$'3\nhttp://not-saved\nq\n'; run req_wizard_edit "$n"
    assert_eq "" "$REQ_LAST_HOST" "cancelling the edit does not change the last host"
    assert_eq "https://other.example.com/v2" "$(req_request_get "$n" host)" "nor the file"

    req_request_write "$D" taken PUT http://z / >/dev/null
    IN=$'1\ntaken\ns\nq\n'; run req_wizard_edit "$n"
    assert_contains "already exists" "$OUT" "a rename onto an existing file is refused"
    [[ -f $n ]]; assert_eq "0" "$?" "the original stays"

    printf '{broken' >"$D/oops.get.json"
    IN=$'q\n'; run req_wizard_edit "$D/oops.get.json"
    assert_eq "1" "$STATUS" "refuses to edit an invalid request"
    assert_contains "fix the file first: $D/oops.get.json" "$OUT" "tells what to do and where the file is"
    assert_eq "{broken" "$(<"$D/oops.get.json")" "the invalid file is not touched"

    IN='<EOF>'; run req_wizard_edit "$n"; assert_eq "1" "$STATUS" "end of input cancels"
}

test_raw_data() {
    echo "wizard: raw data"
    fresh raw
    local bin=$TMP/rawbin f
    mkdir -p "$bin"
    req_request_write "$D" base POST http://x / '{"raw_data":{"a":1}}' >/dev/null
    f=$D/base.post.json

    assert_eq $'{\n  "a": 1\n}' "$(req_raw_text '{"a":1}')" "an object is shown indented"
    assert_eq $'two\nlines' "$(req_raw_text '"two\nlines"')" "a string is shown as it is"
    assert_eq "" "$(req_raw_text '')" "nothing when there is no value"

    IN=$'q\n'; run req_wizard_edit "$f"
    assert_contains "9) raw data     JSON object, 1 keys" "$OUT" "the menu summarizes raw_data"

    # With an editor: a script that replaces the text, as a user would.
    # shellcheck disable=SC2016  # the editor script is run by sh, not expanded here
    fake_editor "$bin/json-ed" 'printf "{\"user\": \"ann\", \"tags\": [1, 2]}\n" >"$1"'
    VISUAL=$bin/json-ed; export VISUAL
    IN=$'9\ns\n'; run req_wizard_edit "$f"
    assert_eq '{"user":"ann","tags":[1,2]}' "$(jq -c .raw_data "$f")" "valid JSON is stored as native JSON"

    # shellcheck disable=SC2016
    fake_editor "$bin/text-ed" 'printf "plain text\nsecond line\n" >"$1"'
    VISUAL=$bin/text-ed
    IN=$'9\n2\ns\n'; run req_wizard_edit "$f"
    assert_contains "Not a JSON object or list" "$OUT" "text that is not JSON is questioned"
    assert_eq $'plain text\nsecond line' "$(jq -r .raw_data "$f")" "2 keeps it as a string"
    assert_eq "string" "$(jq -r '.raw_data | type' "$f")" "stored as a string"
    assert_contains "text, 22 chars" "$(IN=$'q\n'; run req_wizard_edit "$f"; printf '%s' "$OUT")" "the menu summarizes text"

    IN=$'9\n3\ns\n'; run req_wizard_edit "$f"
    assert_eq $'plain text\nsecond line' "$(jq -r .raw_data "$f")" "3 discards the edit"

    # 1 edits again: the second round sees the first round's text.
    # shellcheck disable=SC2016
    fake_editor "$bin/two-step" 'if [ -e "$0.done" ]; then printf "}" >>"$1"; else printf "{\"fixed\": true" >"$1"; : >"$0.done"; fi'
    VISUAL=$bin/two-step
    IN=$'9\n1\ns\n'; run req_wizard_edit "$f"
    assert_eq '{"fixed":true}' "$(jq -c .raw_data "$f")" "1 opens the editor again on the same text"

    # An emptied text clears the field.
    # shellcheck disable=SC2016
    fake_editor "$bin/empty-ed" ': >"$1"'
    VISUAL=$bin/empty-ed
    IN=$'9\ns\n'; run req_wizard_edit "$f"
    assert_eq "null" "$(jq -c '.raw_data' "$f")" "an empty text removes raw_data"

    # A non-JSON Content-Type does not question free text.
    req_request_write "$D" page POST http://x / '{"headers":{"Content-Type":"text/html"}}' >/dev/null
    # shellcheck disable=SC2016
    fake_editor "$bin/html-ed" 'printf "<p>hi</p>\n" >"$1"'
    VISUAL=$bin/html-ed
    IN=$'9\ns\n'; run req_wizard_edit "$D/page.post.json"
    [[ $OUT != *"Not a JSON"* ]]; assert_eq "0" "$?" "no question with a text Content-Type"
    assert_eq "<p>hi</p>" "$(jq -r .raw_data "$D/page.post.json")" "and the text is stored"

    # An editor that fails leaves the field alone.
    # shellcheck disable=SC2016
    fake_editor "$bin/failer" 'echo oops >"$1"; exit 1'
    VISUAL=$bin/failer
    IN=$'9\ns\n'; run req_wizard_edit "$D/page.post.json"
    assert_contains "the editor failed" "$OUT" "an editor failure is reported"
    assert_eq "<p>hi</p>" "$(jq -r .raw_data "$D/page.post.json")" "and raw_data is unchanged"

    # No editor: one prompt line.
    unset VISUAL; EDITOR=''; export EDITOR
    # shellcheck disable=SC2317  # called by req_ask_raw_data
    req_editor() { return 1; }
    IN=$'9\n{"x": [1,2]}\ns\n'; run req_wizard_edit "$f"
    assert_eq '{"x":[1,2]}' "$(jq -c .raw_data "$f")" "without an editor the JSON is typed on one line"
    IN=$'9\n-\ns\n'; run req_wizard_edit "$f"
    assert_eq "null" "$(jq -c .raw_data "$f")" "- clears raw_data"
    IN=$'9\nhello\n2\ns\n'; run req_wizard_edit "$f"
    assert_eq "hello" "$(jq -r .raw_data "$f")" "free text typed on the line is kept as text"
    IN=$'9\n\ns\n'; run req_wizard_edit "$f"
    assert_eq "hello" "$(jq -r .raw_data "$f")" "Enter keeps the default (the current text)"
    unset -f req_editor
    source "$ROOT/lib/core.sh"
    unset EDITOR
}

test_duplicate() {
    echo "wizard: duplicate request"
    fresh dup
    req_request_write "$D" orig POST http://x / '{"description":"d","parameters":{"a":"1"}}' >/dev/null
    f=$D/orig.post.json
    IN=$'copy-one\ns\n'; run req_wizard_duplicate "$f"
    assert_eq "0" "$STATUS" "duplicates and saves"
    c=$D/copy-one.post.json
    [[ -f $c && -f $f ]]; assert_eq "0" "$?" "both files exist"
    assert_eq "copy-one" "$(req_request_get "$c" name)" "the copy has the new name"
    assert_eq '{"a":"1"}' "$(req_request_get "$c" parameters)" "the copy keeps the fields"
    assert_eq "POST" "$(req_request_get "$c" method)" "the copy keeps the method"
    assert_contains "Editing copy-one.post.json" "$OUT" "starts the edit menu on the copy"
    assert_eq "$(req_request_get "$f" host)|$(req_request_get "$f" uri)" "$(req_request_get "$c" host)|$(req_request_get "$c" uri)" "the copy has the host and the uri of the original"
    assert_contains "3) host         $(req_request_get "$f" host)" "$OUT" "and the edit menu on it shows them"

    IN=$'\nq\n'; run req_wizard_duplicate "$f"
    [[ -f $D/orig-copy.post.json ]]; assert_eq "0" "$?" "Enter accepts <name>-copy"
    assert_eq "$D/orig-copy.post.json" "$REQ_LAST_FILE" "cancelling the edit keeps the copy"

    IN=$'copy-one\ncopy-two\nq\n'; run req_wizard_duplicate "$f"
    assert_contains "already exists" "$OUT" "a taken name is refused"
    [[ -f $D/copy-two.post.json ]]; assert_eq "0" "$?" "then asks again"

    fresh dup2; req_request_write "$D" a GET http://x / >/dev/null
    IN='<EOF>'; run req_wizard_duplicate "$D/a.get.json"; assert_eq "1" "$STATUS" "end of input cancels"
    printf '{x' >"$D/b.get.json"
    IN=$'x\n'; run req_wizard_duplicate "$D/b.get.json"; assert_eq "1" "$STATUS" "refuses to duplicate an invalid request"
}

test_mkdir() {
    echo "wizard: new directory"
    fresh mk
    IN=$'sub-dir\n'; run req_wizard_mkdir "$D"
    assert_eq "0" "$STATUS" "creates a subdirectory"
    [[ -d $D/sub-dir ]]; assert_eq "0" "$?" "the directory exists"
    assert_eq "$D/sub-dir" "$REQ_LAST_DIR" "REQ_LAST_DIR points to it"
    run req_wizard_mkdir "$D" "given"; assert_eq "0" "$STATUS" "a name given as argument skips the prompt"
    IN=$'sub-dir\n'; run req_wizard_mkdir "$D" "sub-dir"
    assert_eq "1" "$STATUS" "refuses an existing directory"
    assert_contains "already exists" "$OUT" "says why"
    IN='<EOF>'; run req_wizard_mkdir "$D" "Bad Name"; assert_eq "1" "$STATUS" "refuses an invalid name"
    assert_contains "invalid directory name" "$OUT" "says why"
    IN=$'\n'; run req_wizard_mkdir "$D"; assert_eq "1" "$STATUS" "an empty name cancels"
    IN='<EOF>'; run req_wizard_mkdir "$D"; assert_eq "1" "$STATUS" "end of input cancels"
    assert_eq "2" "$(find "$D" -mindepth 1 | wc -l | tr -d ' ')" "only the two valid directories were created"
}

test_rename_dir() {
    echo "wizard: rename directory"
    fresh rn
    mkdir -p "$D/api/v2" "$D/auth" "$D/taken"
    req_request_write "$D/api" ping GET http://x / >/dev/null

    IN=$'service\n'; run req_wizard_rename_dir "$D/api"
    assert_eq "0" "$STATUS" "renames a directory"
    [[ -d $D/service/v2 && -f $D/service/ping.get.json && ! -e $D/api ]]; assert_eq "0" "$?" "the contents move with it"
    assert_eq "$D/service" "$REQ_LAST_DIR" "REQ_LAST_DIR is the new path"
    assert_contains "Renamed $D/api to $D/service" "$OUT" "the result is reported"

    IN=$'\n'; run req_wizard_rename_dir "$D/service"
    assert_eq "1" "$STATUS" "keeping the default name changes nothing"
    assert_contains "Name unchanged" "$OUT" "and says so"
    [[ -d $D/service ]]; assert_eq "0" "$?" "the directory stays"
    assert_contains "[service]" "$OUT" "the prompt offers the current name as default"

    run req_wizard_rename_dir "$D/service" "taken"
    assert_eq "1" "$STATUS" "refuses a name that already exists"
    assert_contains "already exists" "$OUT" "says why"
    run req_wizard_rename_dir "$D/service" "Bad Name"
    assert_eq "1" "$STATUS" "refuses an invalid name"
    assert_contains "invalid directory name" "$OUT" "says why"

    run req_wizard_rename_dir "$D/service/v2" "v3"
    assert_eq "0" "$STATUS" "renames a subdirectory"
    [[ -d $D/service/v3 && ! -e $D/service/v2 ]]; assert_eq "0" "$?" "it moved"

    IN='<EOF>'; run req_wizard_rename_dir "$D/service"
    assert_eq "1" "$STATUS" "end of input cancels"
    run req_wizard_rename_dir "$D/ghost" "x"
    assert_eq "1" "$STATUS" "a missing directory fails"
}

test_copy_dir() {
    echo "wizard: copy directory"
    fresh cp
    mkdir -p "$D/api/v2" "$D/auth"
    req_request_write "$D/api" ping GET http://x / >/dev/null
    req_request_write "$D/api/v2" deep POST http://x /d '{"raw_data":{"a":1}}' >/dev/null
    ln -s ping.get.json "$D/api/link.json"

    IN=$'\n'; run req_wizard_copy_dir "$D/api"
    assert_eq "0" "$STATUS" "copies a directory with the default name"
    assert_contains "[api-copy]" "$OUT" "the prompt offers <name>-copy"
    assert_eq "$D/api-copy" "$REQ_LAST_DIR" "REQ_LAST_DIR is the copy"
    [[ -f $D/api-copy/ping.get.json && -f $D/api-copy/v2/deep.post.json ]]; assert_eq "0" "$?" "everything inside is copied, subdirectories too"
    cmp -s "$D/api/v2/deep.post.json" "$D/api-copy/v2/deep.post.json"; assert_eq "0" "$?" "with the same content"
    [[ -f $D/api/ping.get.json && -d $D/api/v2 ]]; assert_eq "0" "$?" "the original is untouched"
    [[ -L $D/api-copy/link.json ]]; assert_eq "0" "$?" "symbolic links are copied as links"
    assert_eq "0" "$(req_request_check "$D/api-copy/ping.get.json" 2>/dev/null; echo $?)" "the copied request is valid"

    IN=$'\nfresh-name\n'; run req_wizard_copy_dir "$D/api"
    assert_eq "0" "$STATUS" "a taken default asks again"
    assert_contains "already exists" "$OUT" "and says why"
    [[ -d $D/fresh-name ]]; assert_eq "0" "$?" "using the new name"

    run req_wizard_copy_dir "$D/auth" "auth-two"
    assert_eq "0" "$STATUS" "a name given as argument skips the prompt"
    run req_wizard_copy_dir "$D/auth" "auth-two"
    assert_eq "1" "$STATUS" "refuses an existing target"
    run req_wizard_copy_dir "$D/auth" "Bad Name"
    assert_eq "1" "$STATUS" "refuses an invalid name"
    assert_contains "invalid directory name" "$OUT" "says why"

    run req_wizard_copy_dir "$D/api/v2" "v3"
    assert_eq "0" "$STATUS" "copies a subdirectory"
    [[ -f $D/api/v3/deep.post.json ]]; assert_eq "0" "$?" "next to the original"

    IN='<EOF>'; run req_wizard_copy_dir "$D/api"
    assert_eq "1" "$STATUS" "end of input cancels"
    run req_wizard_copy_dir "$D/ghost" "x"
    assert_eq "1" "$STATUS" "a missing directory fails"
}

test_copy_request() {
    echo "wizard: copy request"
    fresh cr
    req_request_write "$D" orig POST http://x /o '{"description":"d","headers":{"A":"1"},"raw_data":{"k":[1,2]}}' >/dev/null
    printf '{broken' >"$D/oops.get.json"

    printf '{"name":"legacy","method":"GET","url":"http://q.example.com:81/x/y"}\n' >"$D/legacy.get.json"
    run req_wizard_copy_request "$D/legacy.get.json" "legacy-copy"
    assert_eq "1" "$STATUS" "a request with the old url is not copied"
    assert_contains "fix the file first: $D/legacy.get.json" "$OUT" "and the message says where it is"
    [[ ! -e $D/legacy-copy.get.json ]]; assert_eq "0" "$?" "nothing was made"

    IN=$'\n'; run req_wizard_copy_request "$D/orig.post.json"
    assert_eq "0" "$STATUS" "copies a request with the default name"
    assert_contains "[orig-copy]" "$OUT" "the prompt offers <name>-copy"
    assert_eq "$D/orig-copy.post.json" "$REQ_LAST_FILE" "REQ_LAST_FILE is the copy"
    assert_eq "orig-copy" "$(req_request_get "$D/orig-copy.post.json" name)" "the copy has the new name"
    assert_eq "$(jq -c 'del(.name)' "$D/orig.post.json")" "$(jq -c 'del(.name)' "$D/orig-copy.post.json")" "and every other field is the same"
    assert_eq "http://x|/o" "$(req_request_get "$D/orig-copy.post.json" host)|$(req_request_get "$D/orig-copy.post.json" uri)" "the host and the uri of the original are carried"
    assert_contains "Created" "$OUT" "the result is reported"
    [[ $OUT != *"Editing"* ]]; assert_eq "0" "$?" "no edit menu follows"

    IN=$'\nother\n'; run req_wizard_copy_request "$D/orig.post.json"
    assert_contains "already exists" "$OUT" "a taken default asks again"
    [[ -f $D/other.post.json ]]; assert_eq "0" "$?" "using the new name"

    run req_wizard_copy_request "$D/orig.post.json" "given"
    assert_eq "0" "$STATUS" "a name given as argument skips the prompt"
    run req_wizard_copy_request "$D/orig.post.json" "given"
    assert_eq "1" "$STATUS" "refuses an existing target"
    run req_wizard_copy_request "$D/orig.post.json" "Bad Name"
    assert_eq "1" "$STATUS" "refuses an invalid name"
    run req_wizard_copy_request "$D/oops.get.json" "x"
    assert_eq "1" "$STATUS" "refuses an invalid request"
    assert_contains "fix the file first: $D/oops.get.json" "$OUT" "and tells where it is"
    IN='<EOF>'; run req_wizard_copy_request "$D/orig.post.json"
    assert_eq "1" "$STATUS" "end of input cancels"
}

test_remove_request() {
    echo "wizard: remove request"
    fresh rm
    req_request_write "$D" gone GET http://x / >/dev/null
    printf '{broken' >"$D/oops.get.json"

    IN=$'\n'; run req_wizard_remove_request "$D/gone.get.json"
    assert_eq "1" "$STATUS" "Enter keeps the request (the default is no)"
    assert_contains "[y/N]" "$OUT" "the prompt shows the default"
    assert_contains "Remove $D/gone.get.json" "$OUT" "shows the full path first"
    [[ -f $D/gone.get.json ]]; assert_eq "0" "$?" "the file is still there"
    IN=$'n\n'; run req_wizard_remove_request "$D/gone.get.json"
    assert_eq "1" "$STATUS" "n keeps it"
    IN='<EOF>'; run req_wizard_remove_request "$D/gone.get.json"
    assert_eq "1" "$STATUS" "end of input keeps it"
    [[ -f $D/gone.get.json ]]; assert_eq "0" "$?" "still there"

    IN=$'y\n'; run req_wizard_remove_request "$D/gone.get.json"
    assert_eq "0" "$STATUS" "y removes it"
    [[ ! -e $D/gone.get.json ]]; assert_eq "0" "$?" "the file is gone"
    assert_eq "$D/gone.get.json" "$REQ_LAST_FILE" "REQ_LAST_FILE is the removed path"

    IN=$'y\n'; run req_wizard_remove_request "$D/oops.get.json"
    assert_eq "0" "$STATUS" "an invalid request can be removed"
    [[ ! -e $D/oops.get.json ]]; assert_eq "0" "$?" "and it is gone"

    run req_wizard_remove_request "$D/ghost.get.json"
    assert_eq "1" "$STATUS" "a missing request fails"
}

test_remove_dir() {
    echo "wizard: remove directory"
    fresh rd
    local ws=$D/ws out before
    mkdir -p "$ws/api/v2" "$ws/auth" "$D/outside/inner"
    req_request_write "$ws/api" ping GET http://x / >/dev/null
    req_request_write "$ws/api/v2" deep GET http://x / >/dev/null
    printf 'keep' >"$D/outside/precious.txt"

    IN=$'\n'; run req_wizard_remove_dir "$ws/api" "$ws"
    assert_eq "1" "$STATUS" "Enter keeps the directory (the default is no)"
    assert_contains "[y/N]" "$OUT" "the prompt shows the default"
    assert_contains "Remove the directory $ws/api" "$OUT" "the warning has the full path"
    assert_contains "2 files in 1 subdirectories" "$OUT" "and the size of the contents"
    [[ -f $ws/api/v2/deep.get.json ]]; assert_eq "0" "$?" "nothing was removed"
    IN=$'n\n'; run req_wizard_remove_dir "$ws/api" "$ws"; assert_eq "1" "$STATUS" "n keeps it"
    IN='<EOF>'; run req_wizard_remove_dir "$ws/api" "$ws"; assert_eq "1" "$STATUS" "end of input keeps it"
    [[ -d $ws/api ]]; assert_eq "0" "$?" "still there"

    REQ_COLORS=1; IN=$'n\n'; run req_wizard_remove_dir "$ws/api" "$ws"; REQ_COLORS=0
    assert_contains $'\033[31mRemove the directory' "$OUT" "the warning is red"

    IN=$'y\n'; run req_wizard_remove_dir "$ws/api" "$ws"
    assert_eq "0" "$STATUS" "y removes the directory"
    [[ ! -e $ws/api ]]; assert_eq "0" "$?" "with everything inside"
    assert_eq "$ws/api" "$REQ_LAST_DIR" "REQ_LAST_DIR is the directory"
    [[ -d $ws/auth ]]; assert_eq "0" "$?" "other directories are untouched"

    mkdir -p "$ws/auth/sub"; printf 'x' >"$ws/auth/sub/f"
    IN=$'y\n'; run req_wizard_remove_dir "$ws/auth/sub" "$ws"
    assert_eq "0" "$STATUS" "removes a subdirectory"
    [[ ! -e $ws/auth/sub && -d $ws/auth ]]; assert_eq "0" "$?" "only that one"

    # Never outside the workspace: the files stay and nothing is asked.
    IN=$'y\n'; run req_wizard_remove_dir "$D/outside" "$ws"
    assert_eq "1" "$STATUS" "a directory outside the workspace is refused"
    assert_contains "refusing to remove" "$OUT" "with an explanation"
    assert_contains "not a directory inside the workspace" "$OUT" "that names the rule"
    [[ -f $D/outside/precious.txt && -d $D/outside/inner ]]; assert_eq "0" "$?" "its files are safe"
    IN=$'y\n'; run req_wizard_remove_dir "$ws" "$ws"
    assert_eq "1" "$STATUS" "the workspace itself is refused"
    [[ -d $ws/auth ]]; assert_eq "0" "$?" "and is still there"
    IN=$'y\n'; run req_wizard_remove_dir "$D" "$ws"
    assert_eq "1" "$STATUS" "a parent of the workspace is refused"
    [[ -d $ws ]]; assert_eq "0" "$?" "and is still there"
    mkdir -p "$ws/auth/../auth2"
    IN=$'y\n'; run req_wizard_remove_dir "$ws/auth/../../outside" "$ws"
    assert_eq "1" "$STATUS" "a path that climbs out with .. is refused"
    [[ -f $D/outside/precious.txt ]]; assert_eq "0" "$?" "and its files are safe"

    # Symbolic links are never removed, and their target never touched.
    ln -s "$D/outside" "$ws/auth/link"
    IN=$'y\n'; run req_wizard_remove_dir "$ws/auth/link" "$ws"
    assert_eq "1" "$STATUS" "a symbolic link is refused"
    assert_contains "symbolic link" "$OUT" "and the reason is given"
    [[ -f $D/outside/precious.txt && -L $ws/auth/link ]]; assert_eq "0" "$?" "the link and its target stay"
    ln -s "$ws/auth" "$ws/auth-link"
    IN=$'y\n'; run req_wizard_remove_dir "$ws/auth-link" "$ws"
    assert_eq "1" "$STATUS" "a link to a directory inside the workspace is refused too"
    [[ -d $ws/auth && -L $ws/auth-link ]]; assert_eq "0" "$?" "nothing changed"

    run req_wizard_remove_dir "$ws/ghost" "$ws"
    assert_eq "1" "$STATUS" "a missing directory fails"
    run req_wizard_remove_dir "$ws/auth" "$D/no-such-workspace"
    assert_eq "1" "$STATUS" "a missing workspace fails"
    assert_contains "workspace not found" "$OUT" "with a message"
}

# shellcheck disable=SC2016  # a ${key} in single quotes is the text a user types, not an expansion
test_ask_host_uri() {
    echo "wizard: asking for the host and the uri"
    IN=$'https://api.example.com\n'; run req_ask_host ""
    assert_eq "0" "$STATUS" "a host is accepted"
    assert_eq "https://api.example.com" "$REQ_REPLY" "and left in REQ_REPLY"
    assert_contains "Host (e.g. https://api.example.com):" "$OUT" "the prompt gives an example and no default when there is none"
    IN=$'\nhttp://x\n'; run req_ask_host ""
    assert_eq "http://x" "$REQ_REPLY" "an empty host is asked again"
    assert_contains "the host is required" "$OUT" "with the reason"
    IN=$'${base}\n'; run req_ask_host ""
    assert_eq '${base}' "$REQ_REPLY" "a host kept in a variable is a host"
    IN=$'https://a.example.com/v1\n'; run req_ask_host ""
    assert_eq "https://a.example.com/v1" "$REQ_REPLY" "so is one with a base path"
    IN='<EOF>'; run req_ask_host ""; assert_eq "1" "$STATUS" "end of input cancels"

    IN=$'\n'; run req_ask_host "http://last.example.com"
    assert_eq "http://last.example.com" "$REQ_REPLY" "Enter takes the default the caller gives"
    assert_contains "[http://last.example.com]" "$OUT" "and the prompt shows it"
    IN=$'http://other\n'; run req_ask_host "http://last.example.com"
    assert_eq "http://other" "$REQ_REPLY" "an answer replaces it"

    IN=$'/users\n'; run req_ask_uri ""
    assert_eq "0" "$STATUS" "a uri is accepted"
    assert_eq "/users" "$REQ_REPLY" "and left in REQ_REPLY"
    assert_contains "URI (the path, e.g. /users):" "$OUT" "the prompt gives an example"
    IN=$'/users?active=1&page=2\n'; run req_ask_uri ""
    assert_eq "/users?active=1&page=2" "$REQ_REPLY" "a query in the uri is kept"
    IN=$'${path}/x\n'; run req_ask_uri ""
    assert_eq '${path}/x' "$REQ_REPLY" "a uri may start with a variable"
    IN=$'\n/ok\n'; run req_ask_uri ""
    assert_eq "/ok" "$REQ_REPLY" "an empty uri is asked again"
    assert_contains "the uri is required" "$OUT" "with the reason"
    IN=$'users\n/users\n'; run req_ask_uri ""
    assert_eq "/users" "$REQ_REPLY" "a uri without the slash is asked again"
    assert_contains 'the uri must start with "/"' "$OUT" "saying how it must start"
    assert_contains "such as /users" "$OUT" "and giving an example"
    IN=$'?a=1\n/q\n'; run req_ask_uri ""
    assert_eq "/q" "$REQ_REPLY" "a bare query is not a uri either"
    IN=$'\n'; run req_ask_uri "/was"
    assert_eq "/was" "$REQ_REPLY" "the default given is taken with Enter"
    assert_contains "[/was]" "$OUT" "and shown"
    IN='<EOF>'; run req_ask_uri ""; assert_eq "1" "$STATUS" "end of input cancels"
}

# shellcheck disable=SC2016  # the script given to bash -c expands $1 and $2 there, not here
test_edit_clear() {
    echo "wizard: the edit menu clears the screen at every turn"
    command -v python3 >/dev/null 2>&1 || { echo "  skip python3 unavailable"; return; }
    local raw stripped clear=$'\033[H\033[2J' after n
    fresh clear
    req_request_write "$D" base GET http://x /a >/dev/null
    # a terminal is needed to see the clearing: tests/pty_run.py types the answers in a pseudo-terminal
    raw=$(PTY_RAW=1 timeout 60 python3 -I "$ROOT/tests/pty_run.py" $'1\r' $'renamed\r' $'x\r' $'q\r' -- bash -c '
        for f in core ui store config wizard; do source "$1/lib/$f.sh"; done
        req_wizard_edit "$2"' _ "$ROOT" "$D/base.get.json" 2>&1)
    stripped=${raw//"$clear"/}
    n=$(( (${#raw} - ${#stripped}) / ${#clear} ))
    assert_eq "2" "$n" "the screen is cleared at the start and after a field was answered, not after q"
    assert_contains "Editing base.get.json" "$raw" "the menu was drawn"
    after=${raw##*"$clear"}
    assert_contains "Editing base.get.json" "$after" "the last clear is followed by the menu again"
    assert_contains "3) host" "$after" "with its fields"
    assert_contains "choose 1-9, s or q" "$raw" "a wrong choice is explained"
    assert_contains "choose 1-9, s or q" "$after" "and the message is not cleared away before it is read"
    assert_eq "base" "$(jq -r .name "$D/base.get.json")" "the request on disk was not changed by a cancelled edit"
    local out
    out=$(printf 'q\n' | req_wizard_edit "$D/base.get.json" 2>&1)
    assert_not_contains $'\033' "$out" "outside a terminal nothing is printed to clear"
}

# shellcheck disable=SC2016  # the scripts of the fake editors expand $1 when they run, not here
test_edit_manual() {
    echo "wizard: :e with config_manual=yes (the editor)"
    local ed=$TMP/ed f other n
    fresh manual
    req_request_write "$D" base GET http://x /a '{"description":"old","headers":{"A":"1"}}' >/dev/null
    f=$D/base.get.json
    REQ_CONFIG=([config_manual]=yes)

    fake_editor "$ed" 'jq ".uri = \"/changed\"" "$1" >"$1.t" && mv "$1.t" "$1"'
    VISUAL=$ed IN='<EOF>' run req_wizard_edit "$f"
    assert_eq "0" "$STATUS" "an edit that is good is saved"
    assert_contains "Saved $f" "$OUT" "and says where"
    assert_eq "/changed" "$(jq -r .uri "$f")" "the uri changed"
    assert_eq "old" "$(jq -r .description "$f")" "the rest of the request is kept"
    assert_eq "1" "$(jq -r .headers.A "$f")" "headers too"
    assert_eq "$f" "$REQ_LAST_FILE" "REQ_LAST_FILE is the file"
    assert_eq "http://x" "$REQ_LAST_HOST" "REQ_LAST_HOST is its host"
    assert_not_contains "Field to edit" "$OUT" "the field menu is not shown"

    fake_editor "$ed" 'jq ".name = \"renamed\" | .method = \"post\"" "$1" >"$1.t" && mv "$1.t" "$1"'
    VISUAL=$ed IN='<EOF>' run req_wizard_edit "$f"
    assert_eq "0" "$STATUS" "a new name and method are saved"
    [[ -f $D/renamed.post.json && ! -e $f ]]; assert_eq "0" "$?" "the file is renamed and the old one is gone"
    assert_eq "renamed.post.json" "${REQ_LAST_FILE##*/}" "REQ_LAST_FILE follows the rename"
    f=$D/renamed.post.json

    req_request_write "$D" other GET http://o /o >/dev/null; other=$(<"$D/other.get.json"); before=$(<"$f")
    fake_editor "$ed" 'jq ".name = \"other\" | .method = \"GET\"" "$1" >"$1.t" && mv "$1.t" "$1"'
    VISUAL=$ed IN=$'q\n' run req_wizard_edit "$f"
    assert_eq "1" "$STATUS" "a name that exists is refused, and q drops the edit"
    assert_contains "other.get.json already exists" "$OUT" "the message says which file"
    assert_eq "$other" "$(<"$D/other.get.json")" "the other request is untouched"
    assert_eq "$before" "$(<"$f")" "and so is this one"

    fake_editor "$ed" 'echo "{ \"name\": " >"$1"'
    VISUAL=$ed IN=$'q\n' run req_wizard_edit "$f"
    assert_eq "1" "$STATUS" "invalid JSON is not saved"
    assert_contains "invalid JSON" "$OUT" "the message says so"
    assert_contains "$f" "$OUT" "with the path of the request"
    assert_contains "line" "$OUT" "and the place of the error"
    assert_eq "$before" "$(<"$f")" "the request is untouched"

    fake_editor "$ed" 'jq "del(.host)" "$1" >"$1.t" && mv "$1.t" "$1"'
    VISUAL=$ed IN=$'q\n' run req_wizard_edit "$f"
    assert_eq "1" "$STATUS" "a request without a host is not saved"
    assert_contains "the host is required" "$OUT" "the message says what is missing"
    assert_eq "$before" "$(<"$f")" "the request is untouched"

    n=$TMP/pass; rm -f "$n"
    fake_editor "$ed" 'if [ -e '"$n"' ]; then echo "{\"name\":\"renamed\",\"method\":\"POST\",\"host\":\"http://x\",\"uri\":\"/fixed\"}" >"$1"; else : >'"$n"'; echo "{ nope" >"$1"; fi'
    VISUAL=$ed IN=$'\n' run req_wizard_edit "$f"
    assert_eq "0" "$STATUS" "Enter opens the editor again on the same text, and a fix is saved"
    assert_eq "/fixed" "$(jq -r .uri "$f")" "with the fix"
    assert_eq "0" "$(find "$D" -name '.req.*' | wc -l | tr -d ' ')" "no temporary file stays in the directory"

    before=$(<"$f")
    fake_editor "$ed" 'true'
    VISUAL=$ed IN='<EOF>' run req_wizard_edit "$f"
    assert_eq "1" "$STATUS" "an edit with no change is not a save"
    assert_contains "No changes." "$OUT" "and says so"

    fake_editor "$ed" 'exit 3'
    VISUAL=$ed IN='<EOF>' run req_wizard_edit "$f"
    assert_eq "1" "$STATUS" "an editor that fails stops the edit"
    assert_contains "the editor failed" "$OUT" "and says so"
    assert_eq "$before" "$(<"$f")" "the request is as it was"

    local nb=$TMP/no-editor-bin c
    mkdir -p "$nb"
    for c in dirname basename mktemp cp cmp jq rm cat mv; do ln -sf "$(command -v "$c")" "$nb/$c"; done
    VISUAL='' EDITOR='' PATH=$nb IN='<EOF>' run req_wizard_edit "$f"
    assert_eq "1" "$STATUS" "no editor at all stops the edit"
    assert_contains "no editor found" "$OUT" "and says so"
    assert_contains "config_manual" "$OUT" "and how to go back to the menu"

    REQ_CONFIG=([config_manual]=no)
    VISUAL=$ed IN=$'q\n' run req_wizard_edit "$f"
    assert_contains "Field to edit" "$OUT" "with config_manual=no the field menu is what :e shows"
    REQ_CONFIG=()
    VISUAL=$ed IN=$'q\n' run req_wizard_edit "$f"
    assert_contains "Field to edit" "$OUT" "and it is the default"
}

test_ask_name
test_ask_host_uri
test_pairs_and_presets
test_new
test_edit
test_raw_data
test_duplicate
test_mkdir
test_rename_dir
test_copy_dir
test_copy_request
test_remove_request
test_remove_dir
test_edit_manual
test_edit_clear
test_summary
