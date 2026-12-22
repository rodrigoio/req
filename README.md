![Req Logotype](img/req-logo-dark.png)

# req

The interactive request tool for your terminal. A bash + curl utility to register, browse and fire HTTP requests, with persistence in plain JSON files.

> The roadmap lives in `TASKS.md` (in the `req_context` repository); architecture, gotchas and the points to validate with users are in `DEVELOPMENT.md` (in the `req_context` repository).

![Browsing the requests of a project in the req menu](img/screens/04-inside-directory.png)

![A POST request fired from the menu: status, JSON response and timing profile](img/screens/08-post-response.png)

New to `req`? Follow the [step-by-step walkthrough](docs/walkthrough.md), with a screenshot of every screen and feature.

## Requirements

Runtime: bash 4.4+, curl 7.61+ and jq 1.6+ (the oldest versions `req` is tested with, those of RHEL 8). With an older one `req` stops at start, names each dependency with the version it found and the one it needs, and runs nothing; `req --version` and `req --help` still answer. Optional: a pager (`less`, or whatever `$PAGER` names) for the response view (`v`), which just warns when there is none; `req log` uses `tail`, which every GNU system has.

Development only (not needed to use `req`): `shellcheck`, used by `make lint` over `bin/`, `lib/` and `tests/`. When it is not installed, `make lint` just warns and only checks the syntax. The tests need `python3` for the local mock server and skip those cases without it.

## Installation

```sh
make install      # builds release/req.sh and links ~/.local/bin/req to it
make uninstall    # remove the link
```

`make install` runs `make build` and links `~/.local/bin/req` to the file it generates, `release/req.sh` (the same single file that the download below gives), not to the sources in `bin/` and `lib/`. Run it again to rebuild and update. `make uninstall` removes the link, only if it points to that file (or to `bin/req`, from an older install), and leaves the built file. To run the sources while developing, use `bin/req` directly.

To install elsewhere: `make install PREFIX=/usr/local` (or `BINDIR=...`). If the directory is not in your `PATH`, `make install` warns and shows how to add it.

### With a single download

`req` is also published as one self-contained file, `release/req.sh`, with no need for the repository. The `main` branch always has the latest version:

```sh
curl -fsSL --create-dirs -o ~/.local/bin/req https://raw.githubusercontent.com/rodrigoio/req/main/release/req.sh && chmod +x ~/.local/bin/req
req --version
```

To install a specific version, put its branch (`vX.Y.Z`) in the URL instead of `main`. To update, run the same command again. Make sure `~/.local/bin` is in your `PATH`.

## Getting started

```sh
cd my-project
req               # no .req here? it offers to initialize the project: [Y/n]
```

Or explicitly:

```sh
req init          # creates the .req file (workspace=.) and suggests :n to create a request
```

## Usage

```sh
req                               # interactive menu, using the .req of the current directory
req init                          # initialize a project in the current directory
req run path/to/login.post.json   # run one request and show the response and timing profile
req log                           # follow the project's log (tail -F), from another terminal
req --version
req --help                          # the usage and every setting and environment variable, with its default
```

The response is shown in the terminal (indented JSON; text and HTML as received). Nothing is written to disk unless you turn the log on (see "Log"). `req run` exits with 0 whenever an HTTP response arrives, whatever its status code, and with 1 when the request is invalid or nothing came back (the exit code for 4xx and 5xx answers is an open question, see TA.8 in `TASKS.md` (in the `req_context` repository)). Optional variables: `REQ_TIMEOUT` (default 60s) and `REQ_CONNECT_TIMEOUT` (default 10s).

Central state: the first time `req` opens a project (or `req init` creates one) it is registered in `~/.req/projects/<id>/`, where its state lives; `~/.req/current` points to the project in use. If `~/.req` cannot be written, `req` warns once and works without it. `REQ_CONFIG_DIR` changes that directory. See "The central directory" below for every file in it.

### Interactive menu

| Key | Action |
|---|---|
| Up / Down | move the selection (wraps around at the ends) |
| Enter | on a directory, enter it; on a request, open its details; on the details, run it |
| Esc / q | go back (details → list → parent directory, and out of the `:env` menu); at the root Esc does nothing and `q` quits `req` |
| v | show the last response of this session in full screen, in a pager: JSON indented by `jq`, anything else as it came (see "Viewing the response") |
| Ctrl-L | clear the screen: the results of the requests already made go away and the menu is drawn again at the top, with the same selection. It works in every screen, also while you type a command (the text stays) |
| h | open the help, the same as `:h` (on the list and on the details); any key closes it |
| Ctrl-C | quit |
| `:` | enter command mode (see below); `:h` lists every key and command |

The screens have no line of hints at the bottom: press `h` (or type `:h`) to see every key and command. The help closes with any key.

**Viewing the response.** After a request has run, `v` (on the list or on the details) opens its response in a pager, full screen, so a long response can be scrolled and searched instead of read from the terminal's scrollback. A JSON response (a `Content-Type` with `json` and a body `jq` can read) is indented by `jq`; any other body is shown as it came. It is only the body of the last response received in this session, kept in memory: nothing is written to disk and it is gone when `req` quits. The pager is `$PAGER` when it is set (it gets the text without colors, so any pager shows it right), otherwise `less` (with colors for JSON; your `LESS` options are ignored, so the view is always full screen). If neither exists `req` warns, and you can install `less` or set `PAGER`. Leave the pager with its own key (`q` in `less`); Esc does not leave it, because `less` uses Esc as the first byte of its arrow and page keys, so binding it to quit would close the pager at the first arrow key. Ctrl-C inside it belongs to the pager and does not close `req`. Before any request, or when the last request got no response, `v` says so in the warning bar. Do not mix it up with `:v`, which switches the verbose mode.

`req` clears the screen once when the menu starts, so you can see that it is running (`req run`, `req init`, `req log`, `--version` and `--help` never clear it). After that the menu is redrawn in place without clearing the screen: a request's result stays visible and the menu is redrawn right below it, after the `====` line. The selected row is highlighted in bold bright green. Directories show as `dir  name/` and the other rows show the request's colored method. The details screen also shows `raw_data` (indented JSON or text, up to 15 lines) and flags what will not be sent: `parameters` when `raw_data` takes precedence, and both with GET and DELETE. An invalid request shows its problems on the details screen and is not run: the first problem (and how many more there are) stays pinned at the top in an orange bar, and at most 10 problems are listed under the full path of the file. A `url` that is not a usable address (it has whitespace, a scheme other than `http` or `https`, or no host after `://`) is flagged the same way on the details, and again in a warning when the request runs in the menu; it is still sent, and `curl` decides. A `${key}` placeholder is not judged until it is resolved, and a url with no `://` (`localhost:8080/x`) is accepted.

### The header and the notification bars

The first line of the list, its header, starts with the logo of the project, `{❯} Req`: the braces in cyan, the arrow in green and `Req` in bold, or plain text without colors (`NO_COLOR`), with `>` in place of `❯` when the terminal is not UTF-8. After the logo the header shows the path inside the workspace, the position (`3/5`) and, when the terminal is wide enough, the project (the folder of the `.req`) and the environment in use: `{❯} Req /api (3/5)  shop @ dev`. The environment is `REQ_ENV`, `default` when it is not set. The logo is on the list only: the details of a request, the help and the `:env` and `:config` screens do not have it. It is drawn by the menu only: `req run`, `req init`, `req log`, `--version` and `--help` do not print it.

Above the header (at the top of the screen) there are two kinds of bar: orange with black letters, or, without colors (`NO_COLOR`), plain text that starts with `! `. When both are there, the persistent one is on top.

- A **warning** is shown once, above the header, and is gone at the next key. It says that a command was incorrect (an unknown command, nothing selected, a wrong usage, an invalid setting or environment); that a run failed (a variable with no value, a file that cannot be read, a failure of `curl`), with the first line of the error and what follows it as far as it fits, instead of text in the terminal; or that something is wrong with your configuration (a bad line in a settings file, a setting or the log that cannot be written) or with a `url` (see below). When several come at once, the bar shows the first and `(+N more)`. What a command did (`created ...`, `saved ...`, `renamed ...`, the environment you switched to, `:log` and `:v`) is said once in an orange bar of its own, right below the warning bar if there is one, so a warning and a message of the same command are both read; there is no line under the menu any more, and a long message is cut at the width of the terminal. `req run` is not affected: it still writes its warnings and errors to stderr.
- A **persistent** notification is reprinted at every screen for as long as its condition holds, and it cannot be dismissed. The first one is for the root user: when `req` runs as root, a bar warns that the files you create or edit may end up owned by root, which can upset the owner and the permissions of your project's files. Run `req` as the user who owns the project instead.
- On the details screen, a request with problems pins its own bar for as long as it is open: an invalid request shows its first problem (and how many more there are), and an address (the `host` and the `uri` joined) that is not usable shows why.

### Commands

Press `:` to type a command; Enter runs it, Esc (or Backspace on an empty line) cancels.

| Command | Action |
|---|---|
| `:n` | new request in the current directory (the workspace at the root): asks for the name (a slug), method, host and URI (the host offers the last one used in the session, so it is typed once; the URI is the path, such as `/users`, and starts with `/` or a `${key}`), then optionally for a description, a format preset (json, text, html), headers and query. For POST, PUT and PATCH with a preset, it offers to write the body (`raw_data`) in your editor; declining, or choosing no preset, asks for `parameters` instead |
| `:nd [name]` | new directory (alias `:mkdir`). it creates a real subdirectory of the current directory (the workspace at the root) |
| `:ed [name]` | rename the directory under the cursor (asks for the name unless given). The contents move with it; only the last path component changes. On a request it points to `:e` |
| `:cp [name]` | copy the directory (with everything inside, symbolic links copied as links) or the request under the cursor, or the one open on the details screen. It asks for the new name (default `<name>-copy`) and does not open the edit menu |
| `:rm` | remove the selected request (or the one open on the details screen), after a `[y/N]` confirmation; Enter keeps it. It also works on an invalid request. On a directory it removes the directory and everything inside it, after a red warning with the full path and the number of files and subdirectories and the same `[y/N]` question. Only directories inside the workspace are ever deleted, and never a symbolic link |
| `:env [name]` | without an argument, opens a menu of the project's environments to choose from, with a last row to create a new one; with a name, switches the session to it, asking to create it when it does not exist (see "Environments and variables") |
| `:var` / `:vars` | opens the variables of the environment in use (its `vars` file) in your editor: `$VISUAL`, then `$EDITOR`, then `vim`, then `nano`. It makes the file first when it does not exist, and when the editor closes it loads the variables again and reports a bad line (see "Editing the variables"). With no editor it makes the file anyway and says where it is and how to write the variables |
| `:log [yes\|no]` | switch the log of requests and responses for this session (see "Log") |
| `:v [yes\|no]` | switch the verbose mode for this session (alias `:verbose`; see "Verbose") |
| `:config [-g] [key=value]` | without an argument, shows the settings: every known key with its effective value, its default and `project` when the project sets it. With `key=value` (for example `:config time_stats=no`) it checks the key and the value and writes them to the project's file; with `-g` (`:config -g time_stats=no`) it writes the global `~/.req/config` instead. An unknown key or a wrong value is explained and nothing is written |
| `:e` | edit the selected request (or the one open on the details screen) through a field menu (1 name, 2 method, 3 host, 4 uri, 5 description, 6 headers, 7 query, 8 parameters, 9 raw data); the host and the uri are edited apart, each offering its current value, and saving keeps the host as the default of the next `:n`; changing the name or the method renames the file; the screen is cleared at every turn, so the menu is always at the top (after an error it stays, to be read). Option `9) raw data` opens the body in your editor (`$VISUAL`, `$EDITOR`, `vim`, `vi`, like git); without one it asks for a single line (`-` clears). JSON objects and lists are stored as native JSON; other text is stored as a string, and you are offered to edit it again first unless the request has a non-JSON `Content-Type` |
| `:d` | duplicate the selected request under a new name and open the edit menu on the copy |
| `:flags` | every setting and every environment variable `req` reads, with its type, its default and what it does (the same text as `req --help`); any key goes back. It explains, `:config` shows and changes the settings |
| `:h` | help: lists every key and command (alias `:help`); any key goes back. A new command is added to the `REQ_HELP_ROWS` table in `lib/cmd.sh` |
| `:q` | quit, without asking for confirmation |

In the prompts, Enter accepts the default shown in brackets and an empty name cancels; the host and the URI are required, and an empty answer is asked again. In the key/value prompts (headers, query and parameters, in `:n` and `:e`), `key=value` sets an entry (a header is `Authorization=Bearer ${token}`, and the value may hold `=` and `:`), `-key` removes it and an empty line finishes; a line written as `key: value` is refused. Directory and request names are slugs: lowercase letters, digits and hyphens.

## Development

```sh
make test    # run the tests
make lint    # shellcheck (if installed) + syntax check
make check   # lint + tests
make build   # build release/req.sh, the whole tool in one file
```

## Layout

```
bin/req        thin entrypoint (resolves its directory and calls main)
build.sh       builds release/req.sh from bin/req and the modules it sources, comments left out (make build)
release/req.sh the whole tool in one executable file, generated: do not edit it
lib/core.sh    dependencies, errors, external editor and terminal restoration
lib/ui.sh      ANSI colors, terminal helpers and per-method formatting
lib/store.sh   request persistence and the .req project file
lib/http.sh    curl command building, execution, display, timing profile and the pager view of the last response
lib/nav.sh     interactive menu: list, details and keys
lib/notification.sh  the bars at the top of the menu (persistent notifications and the warning)
lib/cmd.sh     command mode (:n :nd :ed :cp :rm :e :d :env :vars :config :flags :h :q) and its help table
lib/wizard.sh  prompts to create, edit, duplicate, rename, copy and remove requests and directories
lib/log.sh     the project's log of the requests sent (`req.log`) and `req log`, which follows it
lib/config.sh  settings (global `~/.req/config` and the project's `config`) and their table of keys
lib/env.sh     environments and variables (loading `vars` and `env/<env>/vars`)
lib/home.sh    the central directory in ~/.req: `key=value` files, projects and the current-project pointer
docs/          user documentation: walkthrough.md, a step-by-step guide with screenshots (img/screens/)
tests/         plain bash tests (no dependencies; see Requirements)
Makefile       test, lint, build, install and uninstall
```

All the code is organized in functions inside `lib/`.

## File format

Each request is a file `<slug>.<method>.json` (methods: GET, POST, PUT, PATCH, DELETE). The slug uses only lowercase letters, digits and hyphens (e.g. `list-users`). The `name` in the JSON is identical to the file's slug and is the label shown in the menu.

```json
{
  "name": "login",
  "method": "POST",
  "host": "https://api.example.com",
  "uri": "/login",
  "description": "Signs the user in",
  "headers": {"Content-Type": "application/json"},
  "query": {},
  "parameters": {"user": "ann"}
}
```

- Required: `name`, `method`, `host` and `uri`. Optional: `description`, `headers`, `query`, `parameters`, `raw_data`, `timeout`, `follow_redirects`, `insecure` and `files`.
- `host` is where the request goes: the scheme and the server, with a port or a base path if there is one (`https://api.example.com`, `http://localhost:8080/v1`), or a `${key}` kept in a variable. `uri` is the path of the request, with its own querystring if you want one (`/users`, `/users?active=1`), and starts with `/` or with a `${key}`. `req` joins the two, with a single `/` between them when the host ends with one and the uri starts with one, and then adds `query`. They are two fields because the host is set once and the uri changes all the time: `:n` offers the last host you used.
- Before 0.7.0 the address was one field, `url`. It is no longer read: a request that still has it is invalid, the details say so, and nothing is sent or changed. To migrate, split it in each file: `"url": "https://api.example.com/users"` becomes `"host": "https://api.example.com", "uri": "/users"` (and `"url": "${host}/users"` becomes `"host": "${host}", "uri": "/users"`).
- `timeout` is the longest the whole request may take, in seconds (a positive number, such as `2.5`). Without it `REQ_TIMEOUT` applies, and then 60. A request that runs out of time fails with curl's exit code 28.
- `follow_redirects` (`true` or `false`, default `false`) follows `3xx` answers, up to `max_redirects` redirects (a setting, 10 by default), and shows the final response (its status, headers and body). Without it a redirect is shown as it is. As curl does, a `301`, `302` or `303` answer to a `POST` is followed with a `GET`; past that limit, or in an endless redirect, the request fails with curl's exit code 47.
- `insecure` (`true` or `false`, default `false`) skips the check of the server's TLS certificate (curl `-k`), for a test server with a self-signed one. Without it such a certificate fails with curl's exit code 60. Use it only on servers you trust.
- `files` sends files: an object of `"field": "path"` (`{"avatar": "photo.png"}`). The request becomes a `multipart/form-data` form (POST, PUT and PATCH), and the `parameters` go in it as text fields (a value starting with `@` is sent as text, never read as a file). A relative path starts at the folder of the request file; `${key}` works in it. A file that does not exist or cannot be read stops the request before anything is sent. `files` and `raw_data` cannot be used together.
- `headers`, `query` and `parameters` are objects with simple values (string, number or boolean). `query` also accepts nested values: an object adds the key in brackets and a list adds `[]`, so `{"filter": {"status": "open"}, "tag": ["a", "b"]}` becomes `filter[status]=open&tag[]=a&tag[]=b` (the brackets are url-encoded; empty objects and lists are left out). `null` is not allowed.
- `query` is appended to the address, url-encoded.
- `raw_data` is the raw body: an object or list (JSON) or a string (any other text).
- Body (sent only with POST, PUT and PATCH; GET and DELETE never send one):
  - `parameters` are form fields, always sent url-encoded.
  - A non-empty `raw_data` is sent as it is and wins over `parameters`. An object or list is sent as compact JSON, with `Content-Type: application/json` unless the request already sets a `Content-Type`; free text gets no automatic `Content-Type`. An empty string means no raw body.
  - Files with the old names `data_parameter` and `data_string` are not migrated; the validation points to the new names.
- Unknown fields or fields with a wrong type invalidate the request.

Subdirectories of the project are real directories.

The `.req` file marks a folder as an initialized `req` project. `req init` writes it with a comment and the variable `workspace`:

```
# req project: this folder was initialized with req.
workspace=.
```

`workspace` is the directory `req` works on: a path **relative to the folder of the `.req`**, or `.` (the folder itself, the default). It must be an existing directory inside the project folder; absolute paths, a `..` that leaves the project and symbolic links in the path are refused. Use it to keep the `req` content in a subfolder (`workspace=requests`) of a folder that has other files. `req init` creates no directory.

The menu root is the workspace, and it lists **everything in it**: every directory (shown as `dir`) and every request file (shown with its method), hidden items aside. Commands act on the item under the cursor according to its type. Directories are read straight from the disk each time, so a folder you create by hand shows up on the next redraw; the `.req` is never rewritten. A `.req` from an earlier version with one directory per line still works: those lines are ignored.

Manually edited files that become invalid are never fixed: `req` only reports the error, with the file's absolute path.

## Settings

Settings are `key=value` lines in two files: `~/.req/projects/<id>/config` (or under `REQ_CONFIG_DIR`) for the open project, and `~/.req/config` for every project. The project's file wins, and a key it leaves out falls back to the global file and then to the default. Show them with `:config` and change one for the project with `:config key=value`; `:config -g key=value` changes the global file. An unknown key or a wrong value in a file is reported as a warning (with the file and line) and ignored.

| key | default | what it does |
|-----|---------|--------------|
| `time_stats` | `yes` | show the timing stages (DNS, TCP, TLS, Wait, Download) after a request runs, in the menu and in `req run` |
| `time_stat_total` | `yes` | show the total time line of that profile |
| `restore_cursor` | `yes` | reopen the menu in the directory and on the item where it was left; `no` always opens at the workspace root |
| `log` | `no` | write the requests and responses to the project's `req.log` (see "Log") |
| `max_redirects` | `10` | the most redirects a request with `follow_redirects` follows; one more fails (curl exit code 47) |
| `log_request_limit` | `500` | lines kept in `req.log`: when it grows past this, the oldest lines are dropped (`0`: no limit) |
| `config_manual` | `no` | `yes`: `:e` opens the request file in your editor (`$VISUAL`, `$EDITOR`, or vim or nano) instead of the field menu. See "Editing in your editor" below |

**Editing in your editor.** With `config_manual=yes` (`:config config_manual=yes`, or `-g` for every project), `:e` opens a copy of the request in your editor. When you close it, `req` reads the name, the method, the host and the URI from it, keeps the other fields and writes the file as the field menu does, with the same checks. If you changed the name or the method the file is renamed, and it is refused when that name is taken. When something is wrong (invalid JSON comes with its line, a missing host, a name that exists) the problem is shown, Enter opens the editor again on the same text and `q` drops the edit; the request on disk is never changed by a bad edit. Without an editor `req` says so and keeps the file as it was.

The position is saved per project in `~/.req/projects/<id>/cursor` when you leave (`:q`, end of input, Ctrl-C). If the directory or the item is gone when you come back, `req` falls back to the nearest existing directory or to the first item.

## The central directory

Everything `req` keeps outside your repository lives in `~/.req` (or `REQ_CONFIG_DIR`), one folder per project, all of it plain text:

```
~/.req/
  config                  global settings (key=value)
  current                 id of the project in use
  projects/<id>/
    project               name= and path= of the project folder
    config                the project's settings (win over the global ones)
    env/<env>/vars        variables of one environment, in a folder of its own (dev, prod, ...)
    cursor                dir= and item= where the menu was left
    req.log               the log of requests and responses (only with log=yes)
```

`<id>` is a slug made from the folder's name (`my-api`, then `my-api-2` for another folder with the same name). Every file is `key=value`, one per line, with blank lines and `#` comments allowed. `req` creates `project`, `cursor`, the `env/` folder and the `default` environment (`env/default`, empty) itself, when it opens the project; `:vars` makes `vars` when you edit it for the first time (and `:config` makes `config`).

## Verbose

With `REQ_VERBOSE=1` in the environment, or after `:v` in the menu (`:v yes` and `:v no` set it explicitly; it lasts until `req` quits), `req` also shows the data it sends: right under the `METHOD url` line, every form field of `parameters` (`a=1`) or every line of `raw_data` gets a dim `>>` in front. A request without data shows nothing extra. Values are the real ones, after `${key}` is replaced. The status line and the headers of the response are shown with `<<` too, just before the usual response display (which prints the body as before), and a blank line separates the two.

## Log

With `log=yes` (`:config log=yes` for the project, `:config -g log=yes` for every project; the default is `no`) each request that runs is appended to `~/.req/projects/<id>/req.log`, just before it is sent. A line per request, in plain text, with line breaks inside a value written as `\n`:

```
2026-11-13T22:30:00-0300 REQUEST file=add.post.json env=dev POST https://api.example.com/users | header: X-Token: abc123 | body: {"name":"ana"}
```

The values are the real ones, after `${key}` is replaced (nothing is masked). `:log` switches the log for the current session the same way (`:log yes`, `:log no`) without touching the setting; it needs an open project. A request that stops before it is sent (invalid file, missing key) is not logged. The log keeps its last `log_request_limit` lines (500 by default; the oldest go first; `0` turns the limit off); each request and each response is one line, however long its body. If the log cannot be written, `req` warns and sends the request anyway. There is no log without an open project. The response follows on the next line, with the status, the Content-Type, the total time and the whole body (there is no size limit), or, when nothing came back, an `ERROR no response (curl exit code N)` line:

```
2026-11-13T22:30:01-0300 RESPONSE status=201 type=application/json total=0.150s | body: {"id":7}
```

### Following the log

`req log` follows the log of the project of the current folder (`tail -n 200 -F` on `~/.req/projects/<id>/req.log`), so you do not have to look for the file: keep the menu open in one terminal and run `req log` in another. It shows the last 200 lines and then each new line as it is written; Ctrl-C ends it. If the log does not exist yet it says so and waits for the file, so it does not matter which terminal you open first (turn the log on with `:log yes` or `:config log=yes`). The folder must hold the `.req` of a project that `req` has opened at least once.

It follows the file by name (`-F`), so it keeps working when `req` trims the log to `log_request_limit` lines. With the log at its limit every new line trims it again, and `tail` then prints the whole log again, so expect repeats in that case (an open point, Q19 in `TASKS.md` in the `req_context` repository).

## Environments and variables

Variables live in the central directory (`~/.req`, or `REQ_CONFIG_DIR`), one folder per project, as plain `key=value` files:

```
~/.req/projects/<id>/env/<env>/vars     one folder per environment, with its file (dev, prod, ...)
```

```
# ~/.req/projects/shop/env/dev/vars
host=https://api.example.com
token=abc123
```

`req` makes the `env/` folder and the `default` environment (its folder and a `vars` file that shows the format in comments) itself when it opens the project, and `:env` makes the others (see "Choosing the environment"); you only fill the files with `key=value` lines. An environment is a folder: a plain file in `env/` (the layout of earlier versions, `env/<env>`) is not an environment, is not listed and is not read; to migrate, rename it, make the folder `env/<env>/` and move the file into it as `vars`. The same goes for a `vars` file at the project level, which earlier versions shared between the environments: copy its lines into the `vars` of each environment that uses them. When a project opens, `req` warns about each such file it finds (the bar at the top shows the first one and `(+N more)`), naming it and saying where its lines go; it never reads, moves or changes them. `:vars` opens the file of the environment in use for you (see "Editing the variables"); any other file you edit with your own editor. Keys use letters, digits and underscores, and cannot start with a digit. Blank lines and `#` comments are fine; the value is everything after the first `=`. Nothing is shared between environments: only the file of the environment in use is read, so a value several environments need is written in each of them, and a `vars` file at the project level (the layout of earlier versions) is not read. Environment names are slugs. A missing file is fine; an invalid one is reported with its path and line, and nothing is loaded. The old `~/.req/env/<env>/secrets.json` is no longer read (there is no migration): if it exists, `req` warns where the variables go now.

### Editing the variables

`:vars` (or `:var`, the same command) opens the variables of the environment in use, its `vars` file, in your editor, so there is no need to know where it is:

1. the editor is `$VISUAL`, then `$EDITOR` (both may carry arguments, as in `code -w`), then `vim`, then `nano`;
2. every environment starts with a `vars` file, private (0600), that has a few comment lines that show the format (when it is missing, `:vars` makes it, with its folder), for example `# host=https://api.example.com`. Remove the `#` and it is a variable, used in a request as `${host}`. Comment lines (`#` as the first character of the line, blank space before it allowed) are never variables, so the examples cost nothing. A `#` after a value is part of the value: there are no comments at the end of a line;
3. the file is edited where it is, not through a copy, and the editor takes over the terminal until it closes;
4. when the editor closes, `req` loads the variables of the environment in use again and says how many there are (`environment: dev (3 variables)`). A bad line is reported at once, with the path and the line, and the file is never fixed for you;
5. with no editor at all, `req` still makes the file and shows where it is and how to write the variables (`key=value`, one per line, for example `host=https://api.example.com`), so you can fill it any other way. Set `$EDITOR`, or install `vim` or `nano`, to use `:vars`.

`:vars` takes no argument and edits only the environment in use: to edit another one, switch to it with `:env` first. Its file is `env/<env>/vars` in the project's folder of `~/.req`, the path `:env` shows when it makes the environment. It needs a project whose state `req` can keep in `~/.req`; without one it warns.

### Placeholders

Write `${key}` in the `host` and the `uri`, in the values of `headers`, `query` and `parameters`, and in `raw_data` (also inside a JSON body) and `req` replaces it before sending. The value comes from, in this order:

1. the process variable `<ENV>_<KEY>`, both in capitals, hyphens of the environment turned into underscores (`${host}` in `dev` is `DEV_HOST`);
2. the environment file `env/<env>/vars`.

The environment is the `REQ_ENV` variable, `default` when it is not set. If a key has no value nothing is sent: the error lists every missing key and says which variable or file would define it. `name` and `description`, and the names of properties, are never replaced. There is no way yet to write a literal `${key}` in a request (see TA.14 in `TASKS.md` (in the `req_context` repository)). The url shown when a request runs is the substituted one.

`req run` takes the project files from the project registered for the current folder, if there is one; otherwise only the process variables apply.

### Choosing the environment

The environment of a session is chosen with `:env`:

- `:env` alone opens a menu of the project's environments (the folders in `env/`). The one in use is marked; up and down move (wrapping around), Enter switches to the one under the selection and Esc (or `q`) leaves things as they were, going back to where you were: the list or the details of a request.
- The last row of the menu, `+ new environment`, asks for a name (a slug; an empty name cancels), makes the environment and switches to it. The name of one that already exists just switches to it.
- `:env <name>` switches straight to the environment, with no menu. If the project has no environment with that name, `req` asks `Create environment "<name>"? [Y/n]`: Enter makes the folder `env/<name>/` with a private file `vars` (comments that show the format) and says where the file is, ready for your `key=value` lines; `n` changes nothing.
- `default` is always offered and accepted, even if its file is gone.
- Switching loads the variables of the environment at once, from its own file, and says how many came in (`environment: dev (3 variables)`). Each environment is its own set: nothing of the previous one stays. A file that is not valid is reported right then, with its path and line, instead of waiting for a request to run: the switch still happens, with nothing loaded, and the file is not touched.
- The variables are read again every time a request runs, so a file you edit while `req` is open counts on the next run.
- The choice is not remembered: the next start uses `REQ_ENV` or `default`.

See the roadmap in `TASKS.md` (in the `req_context` repository).
