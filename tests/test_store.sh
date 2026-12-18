#!/usr/bin/env bash
# Tests for lib/store.sh.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$ROOT/tests/helpers.sh"
source "$ROOT/lib/core.sh"
source "$ROOT/lib/store.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# check_out <file> - output (stderr) of req_request_check.
check_out() { req_request_check "$1" 2>&1; }

test_names() {
    echo "store: names and files"
    assert_eq "login.post.json" "$(req_request_filename login POST)" "file name with lowercase method"
    assert_eq "list-users.patch.json" "$(req_request_filename list-users PATCH)" "slug with hyphen and PATCH"
    assert_eq $'login\tPOST' "$(req_parse_filename /x/login.post.json)" "extracts name and method"
    assert_eq $'api-v2\tPATCH' "$(req_parse_filename api-v2.patch.json)" "slug with a digit"
    req_parse_filename notes.json >/dev/null;        assert_eq "1" "$?" "rejects a file without a method"
    req_parse_filename x.head.json >/dev/null;       assert_eq "1" "$?" "rejects an unsupported method"
    req_parse_filename .get.json >/dev/null;         assert_eq "1" "$?" "rejects an empty name"
    req_parse_filename Login.get.json >/dev/null;    assert_eq "1" "$?" "rejects uppercase"
    req_parse_filename api.v2.get.json >/dev/null;   assert_eq "1" "$?" "rejects a dot in the name"
    req_parse_filename my_name.get.json >/dev/null;  assert_eq "1" "$?" "rejects an underscore"
    local n
    for n in "a/b" ".x" "-x" "x-" "a--b" "A" "a b" ""; do
        req_valid_name "$n"; assert_eq "1" "$?" "invalid slug: \"$n\""
    done
    for n in ok a1 list-users v2-login; do
        req_valid_name "$n"; assert_eq "0" "$?" "valid slug: \"$n\""
    done
    for n in GET post Put patch DELETE; do
        req_valid_method "$n"; assert_eq "0" "$?" "valid method: $n"
    done
}

test_write_read() {
    echo "store: writing and reading"
    local d=$TMP/w out v
    mkdir -p "$d"
    out=$(req_request_write "$d" users GET http://x /users)
    assert_eq "$d/users.get.json" "$out" "returns the created path"
    assert_eq "0" "$(check_out "$d/users.get.json"; echo $?)" "generated request is valid"
    assert_eq "GET" "$(req_request_get "$d/users.get.json" method)" "reads method"
    assert_eq "users" "$(req_request_get "$d/users.get.json" name)" "reads name"
    assert_eq "http://x" "$(req_request_get "$d/users.get.json" host)" "reads host"
    assert_eq "/users" "$(req_request_get "$d/users.get.json" uri)" "reads uri"
    assert_eq "" "$(req_request_get "$d/users.get.json" url)" "and a new request has no url"
    assert_eq "" "$(req_request_get "$d/users.get.json" description)" "empty description"
    assert_eq "{}" "$(req_request_get "$d/users.get.json" headers)" "empty headers"

    req_request_write "$d" create-user patch http://x /u \
        '{"description":"updates","headers":{"Content-Type":"application/json","X-N":5},"parameters":{"a":1,"b":true}}' >/dev/null
    assert_eq "PATCH" "$(req_request_get "$d/create-user.patch.json" method)" "method normalized to uppercase"
    assert_eq "updates" "$(req_request_get "$d/create-user.patch.json" description)" "writes description"
    assert_eq '{"Content-Type":"application/json","X-N":5}' "$(req_request_get "$d/create-user.patch.json" headers)" "writes headers"
    assert_eq '{"a":1,"b":true}' "$(req_request_get "$d/create-user.patch.json" parameters)" "writes parameters"
    assert_eq "" "$(compgen -G "$d/.req.*")" "no temporary files left"

    req_request_write "$d" ordered PUT http://x / '{"parameters":{"a":"1"},"description":"d"}' >/dev/null
    assert_eq '["name","method","host","uri"]' "$(jq -c 'keys_unsorted[0:4]' "$d/ordered.put.json")" "name, method, host and uri come first in the file"
    out=$(req_request_write "$d" x GET http://x /x '{"name":"other","host":"http://other","uri":"/other"}' 2>&1)
    assert_eq "http://x" "$(req_request_get "$d/x.get.json" host)" "arguments win over the json: the host"
    assert_eq "/x" "$(req_request_get "$d/x.get.json" uri)" "and the uri"
    assert_eq "x" "$(req_request_get "$d/x.get.json" name)" "name follows the argument"

    out=$(req_request_write "$d" bad GET http://x / '{oops' 2>&1); assert_eq "1" "$?" "invalid JSON is not written"
    assert_contains "invalid" "$out" "error says the JSON is invalid"
    [[ ! -e $d/bad.get.json ]]; assert_eq "0" "$?" "file was not created"

    out=$(req_request_write "$d" bad2 GET http://x / '{"headers":{"X":[1]}}' 2>&1)
    assert_eq "1" "$?" "a wrong type is not written"
    assert_contains "header \"X\"" "$out" "error names the header"
    [[ ! -e $d/bad2.get.json ]]; assert_eq "0" "$?" "invalid file was not created"
    assert_eq "" "$(compgen -G "$d/.req.*")" "no temporary files after a failure"

    out=$(req_request_write "$d" "My Name" GET http://x / 2>&1);  assert_eq "1" "$?" "a name outside the slug format is refused"
    assert_contains "slug" "$out" "error mentions the slug"
    req_request_write "$d" x HEAD http://x / >/dev/null 2>&1;     assert_eq "1" "$?" "an invalid method is refused"
    out=$(req_request_write "$d" nope GET "" /x 2>&1);             assert_eq "1" "$?" "an empty host is refused"
    assert_contains "host is required" "$out" "error mentions the host"
    out=$(req_request_write "$d" nope GET http://x "" 2>&1);       assert_eq "1" "$?" "an empty uri is refused"
    assert_contains "uri is required" "$out" "error mentions the uri"
    out=$(req_request_write "$d" nope GET http://x users 2>&1);    assert_eq "1" "$?" "a uri without the leading slash is refused"
    assert_contains 'must start with "/"' "$out" "error says how it must start"
    [[ ! -e $d/nope.get.json ]]; assert_eq "0" "$?" "and nothing was written for the refused ones"
    req_request_write "$TMP/missing" x GET http://x / >/dev/null 2>&1; assert_eq "1" "$?" "a missing directory is refused"
}

test_invalid_manual() {
    echo "store: manually edited JSON"
    local d=$TMP/m out before after v
    mkdir -p "$d"
    printf '{"name": "a" "method": "GET"}\n' >"$d/a.get.json"
    before=$(cat "$d/a.get.json")
    out=$(check_out "$d/a.get.json"); assert_eq "1" "$(req_request_check "$d/a.get.json" 2>/dev/null; echo $?)" "invalid syntax fails"
    assert_contains "a.get.json" "$out" "error names the file"
    assert_contains "invalid JSON" "$out" "error says invalid JSON"
    after=$(cat "$d/a.get.json")
    assert_eq "$before" "$after" "file was not changed"

    out=$(cd "$d" && req_request_check a.get.json 2>&1)
    assert_contains "req: error: $d/a.get.json: invalid JSON" "$out" "a relative path is reported as an absolute one"

    printf '{"name":"b","method":"GET","host":"http://x","uri":"/","headers":[],"query":"x"}\n' >"$d/b.get.json"
    out=$(check_out "$d/b.get.json")
    assert_contains 'field "headers" must be an object' "$out" "headers with a wrong type"
    assert_contains 'field "query" must be an object' "$out" "query with a wrong type"

    out=$(cd "$d" && req_request_check b.get.json 2>&1)
    assert_contains "req: error: $d/b.get.json: field \"headers\" must be an object" "$out" "each problem carries the absolute path"

    printf '{"name":"c","method":"POST","host":"http://x","uri":"/"}\n' >"$d/c.get.json"
    assert_contains "differs from the file name" "$(check_out "$d/c.get.json")" "method differs from the file"

    printf '{"name":"other","method":"GET","host":"http://x","uri":"/"}\n' >"$d/d.get.json"
    out=$(check_out "$d/d.get.json")
    assert_contains 'field "name" ("other") differs from the file name ("d")' "$out" "name differs from the file"

    printf '{"method":"GET","host":"http://x","uri":"/"}\n' >"$d/e.get.json"
    assert_contains 'field "name" is required' "$(check_out "$d/e.get.json")" "missing name"

    printf '{"name":"f","method":"GET"}\n' >"$d/f.get.json"
    assert_contains 'field "host" is required' "$(check_out "$d/f.get.json")" "missing host"
    assert_contains 'field "uri" is required' "$(check_out "$d/f.get.json")" "missing uri"
    printf '{"name":"f2","method":"GET","url":""}\n' >"$d/f2.get.json"
    assert_contains 'field "url" was split into "host" and "uri"' "$(check_out "$d/f2.get.json")" "the old url is refused whatever it holds"
    printf '{"name":"f3","method":"GET","url":42}\n' >"$d/f3.get.json"
    assert_contains 'field "url" was split into "host" and "uri"' "$(check_out "$d/f3.get.json")" "even with a wrong type"

    printf '[]\n' >"$d/g.get.json"
    assert_contains "the root must be an object" "$(check_out "$d/g.get.json")" "root is not an object"

    printf '{"name":"h","method":"GET","host":"http://x","uri":"/"}\n' >"$d/h.get.json"
    assert_eq "0" "$(req_request_check "$d/h.get.json" 2>/dev/null; echo $?)" "optional fields may be missing"

    printf '{"name":"i","method":"HEAD","host":"http://x","uri":"/"}\n' >"$d/i.get.json"
    assert_contains 'method "HEAD" is not supported' "$(check_out "$d/i.get.json")" "method outside the list"

    printf '{"name":"Bad Name","method":"GET","host":"http://x","uri":"/"}\n' >"$d/j.get.json"
    assert_contains "slug" "$(check_out "$d/j.get.json")" "name outside the slug format"

    printf '{"name":"k","method":"GET","host":"http://x","uri":"/","descr":"x","retries":5}\n' >"$d/k.get.json"
    out=$(check_out "$d/k.get.json")
    assert_contains 'unknown field "descr"' "$out" "unknown field is invalidated"
    assert_contains 'unknown field "retries"' "$out" "another unknown field"
    printf '{"name":"t1","method":"GET","host":"http://x","uri":"/","timeout":2.5}\n' >"$d/t1.get.json"
    assert_eq "0" "$(req_request_check "$d/t1.get.json" 2>/dev/null; echo $?)" "timeout accepts a positive number"
    printf '{"name":"f1","method":"GET","host":"http://x","uri":"/","follow_redirects":true}\n' >"$d/f1.get.json"
    assert_eq "0" "$(req_request_check "$d/f1.get.json" 2>/dev/null; echo $?)" "follow_redirects accepts a boolean"
    for v in '"yes"' 1 null '"true"'; do
        printf '{"name":"f2","method":"GET","host":"http://x","uri":"/","follow_redirects":%s}\n' "$v" >"$d/f2.get.json"
        assert_contains 'field "follow_redirects" must be true or false' "$(check_out "$d/f2.get.json")" "follow_redirects $v is refused"
    done
    printf '{"name":"s1","method":"GET","host":"https://x","uri":"/","insecure":true}\n' >"$d/s1.get.json"
    assert_eq "0" "$(req_request_check "$d/s1.get.json" 2>/dev/null; echo $?)" "insecure accepts a boolean"
    for v in '"yes"' 1 null; do
        printf '{"name":"s2","method":"GET","host":"https://x","uri":"/","insecure":%s}\n' "$v" >"$d/s2.get.json"
        assert_contains 'field "insecure" must be true or false' "$(check_out "$d/s2.get.json")" "insecure $v is refused"
    done
    printf '{"name":"u1","method":"POST","host":"http://x","uri":"/","files":{"doc":"a.txt"},"parameters":{"n":"1"}}\n' >"$d/u1.post.json"
    assert_eq "0" "$(req_request_check "$d/u1.post.json" 2>/dev/null; echo $?)" "files with parameters is valid"
    printf '{"name":"u2","method":"POST","host":"http://x","uri":"/","files":["a.txt"]}\n' >"$d/u2.post.json"
    assert_contains 'field "files" must be an object' "$(check_out "$d/u2.post.json")" "files must be an object"
    printf '{"name":"u3","method":"POST","host":"http://x","uri":"/","files":{"doc":1,"b":""}}\n' >"$d/u3.post.json"
    out=$(check_out "$d/u3.post.json")
    assert_contains 'files "doc": the value must be a file path' "$out" "a file value must be a string"
    assert_contains 'files "b": the value must be a file path' "$out" "and not empty"
    printf '{"name":"u4","method":"POST","host":"http://x","uri":"/","files":{"doc":"a.txt"},"raw_data":{"a":1}}\n' >"$d/u4.post.json"
    assert_contains '"files" and "raw_data" cannot be used together' "$(check_out "$d/u4.post.json")" "files and raw_data conflict"
    printf '{"name":"u5","method":"POST","host":"http://x","uri":"/","files":{},"raw_data":{"a":1}}\n' >"$d/u5.post.json"
    assert_eq "0" "$(req_request_check "$d/u5.post.json" 2>/dev/null; echo $?)" "an empty files object does not conflict"
    printf '{"name":"n1","method":"GET","host":"http://x","uri":"/","query":{"f":{"a":1,"b":{"c":"x"}},"t":["x",2,true],"e":[]}}\n' >"$d/n1.get.json"
    assert_eq "0" "$(req_request_check "$d/n1.get.json" 2>/dev/null; echo $?)" "query accepts nested objects and lists of scalars"
    for v in '{"a":null}' '[null]' '[[1],{"a":[{"b":null}]}]' 'null'; do
        printf '{"name":"n2","method":"GET","host":"http://x","uri":"/","query":{"f":%s}}\n' "$v" >"$d/n2.get.json"
        assert_contains 'query "f": the value must be a string, number or boolean, or a list or object of them' "$(check_out "$d/n2.get.json")" "query value $v is refused"
    done
    printf '{"name":"n3","method":"GET","host":"http://x","uri":"/","query":["a"]}\n' >"$d/n3.get.json"
    assert_contains 'field "query" must be an object' "$(check_out "$d/n3.get.json")" "query itself must still be an object"
    printf '{"name":"n4","method":"GET","host":"http://x","uri":"/","headers":{"X":{"a":1}}}\n' >"$d/n4.get.json"
    assert_contains 'header "X": the value must be a string, number or boolean' "$(check_out "$d/n4.get.json")" "headers stay flat"
    req_request_fields "$d/n1.get.json"
    assert_eq $'f[a]=1\nf[b][c]=x\nt[]=x\nt[]=2\nt[]=true' "$(printf '%s\n' "${REQ_F_QUERY[@]}")" "the details show the flattened query"
    for v in 0 -1 '"5"' true null '[1]'; do
        printf '{"name":"t2","method":"GET","host":"http://x","uri":"/","timeout":%s}\n' "$v" >"$d/t2.get.json"
        assert_contains 'field "timeout" must be a positive number of seconds' "$(check_out "$d/t2.get.json")" "timeout $v is refused"
    done

    printf '{"name":"o","method":"POST","host":"http://x","uri":"/","data_parameter":{"a":"1"}}\n' >"$d/o.post.json"
    assert_contains '"data_parameter" was renamed to "parameters"' "$(check_out "$d/o.post.json")" "the old name points to the new one"
    printf '{"name":"l","method":"POST","host":"http://x","uri":"/","data_string":"x"}\n' >"$d/l.post.json"
    assert_contains '"data_string" was renamed to "raw_data"' "$(check_out "$d/l.post.json")" "the old data_string points to raw_data"
    for v in '{"a":{"b":[1]}}' '[1,"x"]' '"free text"' '""'; do
        printf '{"name":"r","method":"POST","host":"http://x","uri":"/","raw_data":%s}\n' "$v" >"$d/r.post.json"
        assert_eq "0" "$(req_request_check "$d/r.post.json" 2>/dev/null; echo $?)" "raw_data $v is valid"
    done
    for v in 5 true null; do
        printf '{"name":"r","method":"POST","host":"http://x","uri":"/","raw_data":%s}\n' "$v" >"$d/r.post.json"
        assert_contains 'must be an object, a list or a string' "$(check_out "$d/r.post.json")" "raw_data $v is invalid"
    done

    printf '{"name":"m","method":"GET","host":"http://x","uri":"/","description":5}\n' >"$d/m.get.json"
    assert_contains '"description" must be a string' "$(check_out "$d/m.get.json")" "description with a wrong type"

    printf '{"name":"n","method":"GET","host":"http://x","uri":"/","headers":{"X-A":{"b":1},"X B":"v","X-C":"a\\nb","X-D":null}}\n' >"$d/n.get.json"
    out=$(check_out "$d/n.get.json")
    assert_contains 'header "X-A": the value must be' "$out" "header with an object value"
    assert_contains 'header "X B": invalid name' "$out" "header with an invalid name"
    assert_contains 'header "X-C": the value must not contain line breaks' "$out" "header with a line break"
    assert_contains 'header "X-D": the value must be' "$out" "header with a null value"

    printf '{"name":"o","method":"GET","host":"http://x","uri":"/","headers":{"X-A":"v","X-N":1,"X-B":true},"query":{"a":1,"b":"c","d":false}}\n' >"$d/o.get.json"
    assert_eq "0" "$(req_request_check "$d/o.get.json" 2>/dev/null; echo $?)" "headers and query with simple values are valid"

    printf '{"name":"p","method":"POST","host":"http://x","uri":"/","parameters":{"a":{"b":1},"c":[1]}}\n' >"$d/p.post.json"
    out=$(check_out "$d/p.post.json")
    assert_contains 'parameters "a": the value must be' "$out" "parameters with an object"
    assert_contains 'parameters "c": the value must be' "$out" "parameters with a list"

    printf '{"name":"q","method":"GET","host":"http://x","uri":"/"}\n' >"$d/Q Name.get.json"
    assert_contains "does not follow" "$(check_out "$d/Q Name.get.json")" "file outside the pattern"
}

test_project() {
    echo "store: .req file"
    local p=$TMP/proj out
    mkdir -p "$p/api" "$p/auth" "$p/empty"
    printf '# project\napi\n\n  auth/  \n' >"$p/.req"
    assert_eq "$p/.req" "$(req_project_find "$p")" "finds the .req"
    req_project_find "$p/api" >/dev/null; assert_eq "1" "$?" "no .req in the directory"
}

test_init() {
    echo "store: project initialization"
    local d=$TMP/init out
    mkdir -p "$d"
    req_project_init "$d"; assert_eq "0" "$?" "initializes an empty directory"
    [[ -f $d/.req ]]; assert_eq "0" "$?" "creates the .req"
    assert_eq "$d/.req" "$(find "$d" -mindepth 1 | tr -d '\n')" "and nothing else (no directories)"
    assert_contains "workspace=." "$(cat "$d/.req")" "the .req has workspace=."
    assert_contains "# req project" "$(cat "$d/.req")" "and a comment header"
    out=$(req_project_init "$d" 2>&1); assert_eq "1" "$?" "does not overwrite an existing .req"
    assert_contains "already exists" "$out" "error explains why"
    out=$(req_project_init "$TMP/missing" 2>&1); assert_eq "1" "$?" "fails in a missing directory"
    assert_contains "does not exist" "$out" "error names the problem"
    mkdir -p "$TMP/init/nested"
    req_project_init "$TMP/init/nested" >/dev/null 2>&1 && req_project_find "$TMP/init/nested" >/dev/null
    assert_eq "0" "$?" "works in a nested directory"
}

test_list() {
    echo "store: listing"
    local d=$TMP/l out
    mkdir -p "$d/zeta" "$d/alpha-dir" "$d/.hidden"
    : >"$d/readme.md"
    printf '{}\n' >"$d/notes.json"
    printf '{}\n' >"$d/Upper.get.json"
    req_request_write "$d" beta POST http://x / >/dev/null
    req_request_write "$d" alpha GET http://x / >/dev/null
    req_request_write "$d" alpha DELETE http://x / >/dev/null
    req_request_write "$d" alpha PATCH http://x / >/dev/null
    out=$(req_list_dir "$d")
    assert_eq "$(printf 'd\talpha-dir\t%s/alpha-dir\nd\tzeta\t%s/zeta\nr\talpha\tDELETE\t%s/alpha.delete.json\nr\talpha\tGET\t%s/alpha.get.json\nr\talpha\tPATCH\t%s/alpha.patch.json\nr\tbeta\tPOST\t%s/beta.post.json' "$d" "$d" "$d" "$d" "$d" "$d")" \
        "$out" "directories first, then requests, sorted; ignores hidden and non-matching files"
    out=$(req_list_dir "$TMP/missing" 2>&1); assert_contains "does not exist" "$out" "missing directory"
    mkdir -p "$TMP/blank"
    assert_eq "" "$(req_list_dir "$TMP/blank")" "empty directory"
}

# host_check <json> - the problems of a request with this content (empty when it is valid), as a request file
# named a.get.json.
host_check() {
    local f=$TMP/host/a.get.json
    mkdir -p "$TMP/host"
    printf '%s\n' "$1" >"$f"
    req_request_check "$f" 2>&1 | sed "s#^req: error: $f: ##"
}

# shellcheck disable=SC2016  # the placeholders in the single quotes are literal text, not expansions
test_address_fields() {
    echo "store: host and uri"
    local out
    out=$(host_check '{"name":"a","method":"GET","host":"https://api.example.com","uri":"/users"}')
    assert_eq "" "$out" "a request with a host and a uri is valid"
    assert_eq "" "$(host_check '{"name":"a","method":"GET","host":"${host}","uri":"${path}"}')" "a placeholder is fine in both fields"
    assert_eq "" "$(host_check '{"name":"a","method":"GET","host":"https://a.b/v1/","uri":"/users?active=1"}')" "a base path in the host and a query in the uri"

    out=$(host_check '{"name":"a","method":"GET","url":"https://api.example.com/users"}')
    assert_contains 'field "url" was split into "host" and "uri"' "$out" "the old url is refused with a pointer"
    assert_contains '"host": "https://api.example.com", "uri": "/users"' "$out" "that shows the split on an example"
    [[ $out != *"is required"* ]]; assert_eq "0" "$?" "and says nothing else when that is all there is to fix"
    assert_eq '{"name":"a","method":"GET","url":"https://api.example.com/users"}' "$(<"$TMP/host/a.get.json")" "the file is never changed to fix it"
    assert_contains 'field "url" was split' \
        "$(host_check '{"name":"a","method":"GET","url":"http://x","host":"http://x","uri":"/a"}')" "a url beside host and uri is refused too"
    assert_eq 'field "uri" is required (string)' "$(host_check '{"name":"a","method":"GET","host":"http://x"}')" "a host without a uri"
    assert_eq 'field "host" is required (string)' "$(host_check '{"name":"a","method":"GET","uri":"/a"}')" "a uri without a host"
    assert_eq 'field "host" is required (string)' "$(host_check '{"name":"a","method":"GET","host":"","uri":"/a"}')" "an empty host"
    assert_eq 'field "uri" is required (string)' "$(host_check '{"name":"a","method":"GET","host":"http://x","uri":""}')" "an empty uri"
    assert_eq 'field "host" is required (string)' "$(host_check '{"name":"a","method":"GET","host":7,"uri":"/a"}')" "a host that is not a string"
    assert_eq 'field "uri" is required (string)' "$(host_check '{"name":"a","method":"GET","host":"http://x","uri":["/a"]}')" "a uri that is not a string"
    out=$(host_check '{"name":"a","method":"GET","host":"http://x","uri":"users"}')
    assert_contains 'field "uri" must start with "/"' "$out" "a uri without the leading slash"
    assert_contains 'such as /users' "$out" "and the message gives an example"
}

test_address_fields_read() {
    echo "store: reading host and uri"
    local f=$TMP/read
    mkdir -p "$f"
    printf '{"name":"a","method":"GET","host":"http://x/","uri":"/p"}\n' >"$f/a.get.json"
    req_request_fields "$f/a.get.json"
    assert_eq "http://x/" "$REQ_F_HOST" "the host is read"
    assert_eq "/p" "$REQ_F_URI" "the uri is read"
    assert_eq "http://x/p" "$REQ_F_ADDR" "the address is the two joined, one slash at the junction"
    printf '{"name":"b","method":"GET","host":"http://y","uri":"/q"}\n' >"$f/b.get.json"
    req_request_fields "$f/b.get.json"
    assert_eq "http://y|/q|http://y/q" "$REQ_F_HOST|$REQ_F_URI|$REQ_F_ADDR" "a second call replaces the first: host, uri and address"
}

test_names
test_write_read
test_invalid_manual
test_address_fields
test_address_fields_read
test_project
test_init
test_list
test_summary
