# req walkthrough

A step-by-step guide to `req` for the end user: from the first `req init` to firing a request, switching environments
and tuning the settings. Every step has a screenshot taken from a real session on a sample project, `shop-api`.

> This is a user guide. The complete reference (every key, command, setting and file format) is in the
> [README](../README.md).

## Contents

1. [What you will need](#1-what-you-will-need)
2. [Start a project](#2-start-a-project)
3. [Browse your requests](#3-browse-your-requests)
4. [Create a request](#4-create-a-request)
5. [Read a request and run it](#5-read-a-request-and-run-it)
6. [Edit a request](#6-edit-a-request)
7. [Environments and variables](#7-environments-and-variables)
8. [Organize with directories](#8-organize-with-directories)
9. [Run a single request from the shell](#9-run-a-single-request-from-the-shell)
10. [Help and settings](#10-help-and-settings)
11. [Cheat sheet](#11-cheat-sheet)

---

## 1. What you will need

`req` is a bash + curl tool: you need `bash` 4.4+, `curl` 7.61+ and `jq` 1.6+. Install it from the repository with
`make install`, or with a single download (see "Installation" in the [README](../README.md#installation)), and check it
with:

```sh
req --version
```

The screens below use a project called `shop-api` and a local test API on `http://localhost:8080`.

---

## 2. Start a project

A `req` project is a folder with a `.req` file. Go to the folder of your API and run `req init`:

```sh
cd ~/new-api
req init
```

![req init](../img/screens/01-init.png)

`req` creates the `.req` file (the workspace is the folder itself, `.`) and tells you what to do next: use `:n` to
create a request. You can also just run `req` in a folder that has no `.req`: it offers to initialize the project
(`[Y/n]`).

Requests are plain JSON files, so they live in your repository, next to your code, and can be versioned with it.

---

## 3. Browse your requests

Run `req` inside the project to open the interactive menu.

![The root of the project](../img/screens/02-list.png)

The first line is the **header**: the logo `{❯} Req`, the path you are in (`/` is the root of the workspace), your
position in the list (`1/4`), then the project and the environment in use (`shop-api @ dev`). Below it, every item of
the directory: `dir` rows are directories and the other rows are requests, each with its HTTP method in color
(`GET health`). The selected row is the bold green one, marked with `▶`.

| Key | What it does |
|---|---|
| Up / Down | move the selection (it wraps around at the ends) |
| Enter | open the directory or request under the selection |
| Esc / `q` | go back one level (at the root, `q` quits) |
| `h` | help with every key and command |

![Moving the selection](../img/screens/03-directories.png)

Press Down and the selection moves: here it is on `products/`. Press Enter to go inside.

![Inside a directory](../img/screens/04-inside-directory.png)

The header now shows the path (`/products`) and the position (`1/6`). Each method has its own color, so a `DELETE` is
hard to mistake for a `GET`. Esc takes you back to the parent directory.

> `req` remembers where you left the menu and reopens it there next time (setting `restore_cursor`, on by default).

---

## 4. Create a request

Press `:` to enter command mode and type `n` (`:n`) to create a request in the current directory. `req` asks, one
question at a time:

![Creating a request](../img/screens/05-new-request.png)

1. **Name**: a slug (lowercase letters, digits and hyphens), such as `list-reviews`. An empty name cancels.
2. **Method**: `GET`, `POST`, `PUT`, `PATCH` or `DELETE` (Enter accepts the default in brackets).
3. **Host**: where the request goes. It can be a `${placeholder}`, as in the screen (`${host}`), so the same request
   works in every environment (see [section 7](#7-environments-and-variables)). `req` offers the last host you used, so
   you type it only once.
4. **URI**: the path, such as `/products/1/reviews`. It starts with `/` or with a `${key}`.
5. **Optional fields**: answer `y` to also set a description, a format preset, headers and query.
   - **Format preset**: `json`, `text`, `html` or `none`. A preset fills in the `Content-Type` and `Accept` headers
     for you.
   - **Headers** and **Query**: type `key=value` (for example `Authorization=Bearer ${token}` or `limit=10`), one per
     line. `-key` removes an entry and an empty line finishes the list.
   - For `POST`, `PUT` and `PATCH` it also offers to write the body (`raw_data`) in your editor, or to ask for form
     `parameters`.

When the last question is answered, the request is saved as a file:

![The request was created](../img/screens/06-created.png)

The confirmation shows the file, `products/search-products.get.json`, and an orange bar repeats it
(`created search-products.get.json`). The menu is drawn again right below, with the new request already selected.

---

## 5. Read a request and run it

### The details screen

Press Enter on a request to see its details, without sending anything yet.

![Request details](../img/screens/07-details.png)

You see the method and name, the `host` and `uri`, the description, the headers and the body (`Raw data`, shown as
indented JSON). Placeholders such as `${host}` and `${token}` are shown as written: they are replaced only when the
request runs. If the request has a problem (a missing field, a bad address), the first problem is pinned at the top in
an orange bar and the request is not sent.

### Run it

Press Enter again, on the details, to run the request.

![Response to a POST](../img/screens/08-post-response.png)

For each request `req` shows, in this order:

- the **method and the final address**, with the placeholders already replaced
  (`POST http://localhost:8080/products`);
- the **status** and the content type (`HTTP 201  application/json`);
- the **body**, as indented, colored JSON (text and HTML are shown as they came);
- the **timing profile**: DNS, TCP, TLS (only on https), Wait, Download and Total, in milliseconds, with a bar for the longest stage;
- a `====` line, and the **details of the request** again, right below, so you can compare what you sent with what you
  got.

A request with a query is run the same way:

![Response to a GET with query](../img/screens/09-get-response.png)

The `query` of `list-products` (`page=1`, `limit=20`) is added to the address, url-encoded
(`/products?page=1&limit=20`).

Two keys help with long answers:

- `v` opens the last response in a pager (`less`), full screen, to scroll and search. Leave it with `q`.
- Ctrl-L clears the screen and draws the menu again at the top.

The timing profile can be turned off with the settings `time_stats` and `time_stat_total` (see
[section 10](#10-help-and-settings)).

---

## 6. Edit a request

With a request selected, type `:e` to edit it.

![The edit menu](../img/screens/11-edit.png)

The edit menu lists every field with its current value: name, method, host, uri, description, headers, query,
parameters and raw data (`3 entries`, `JSON object, 1 keys`). Type the number of a field to change it, then:

- `s` saves and leaves;
- `q` cancels without changing anything.

Changing the name or the method renames the file for you (`update-stock.patch.json`, for example). The request on disk
changes only when you save, and only if the result is valid.

Related commands, all typed after `:`:

| Command | What it does |
|---|---|
| `:e` | edit the selected request |
| `:d` | duplicate it under a new name and open the edit menu on the copy |
| `:cp [name]` | copy a request or a whole directory |
| `:rm` | remove it, after a `[y/N]` question |

> Prefer your own editor? Set `config_manual=yes` (see [section 10](#10-help-and-settings)) and `:e` opens the request
> file in `$VISUAL` or `$EDITOR`, then saves it with the same checks.

---

## 7. Environments and variables

The same request usually has to run against more than one server: local, staging, production. Instead of copying the
request, write the parts that change as `${placeholders}` (the screens use `${host}` and `${token}`) and keep their
values in an **environment**.

Type `:env` to see the environments of the project:

![The environments menu](../img/screens/12-environments.png)

The one in use is marked (`dev (in use)`), and the header shows it too (`shop-api @ dev`). Move with Up and Down and
press Enter to switch. The last row, `+ new environment`, asks for a name and creates it. You can also go straight to
one with `:env prod`.

Each environment is a file of `key=value` lines, which you open with `:vars`:

```
host=http://localhost:8080
token=abc123
```

Good to know:

- the variables are read again every time a request runs, so you can edit them without leaving `req`;
- the values are not in your repository: they live in `~/.req/projects/<id>/env/<env>/vars`, so tokens stay out of
  version control;
- a process variable named `<ENV>_<KEY>` (`DEV_TOKEN`) wins over the file;
- a request with a placeholder that has no value is not sent, and the error names the missing key;
- outside the menu, pick the environment with `REQ_ENV`, as in [section 9](#9-run-a-single-request-from-the-shell).

---

## 8. Organize with directories

Directories are real folders, so you can group the requests of a project the way you like (`auth/`, `orders/`,
`products/`...).

### Create

Type `:nd payments` (or just `:nd` and it asks the name). The alias is `:mkdir`.

![A new directory](../img/screens/13-new-directory.png)

The directory is made, an orange bar confirms it (`created directory payments`), and the menu is drawn again with the
selection on it. Directories stay in alphabetical order, before the requests.

### Rename and copy

- `:ed [name]` renames the directory under the cursor; its contents move with it.
- `:cp [name]` copies a directory with everything inside it (default name `<name>-copy`).

### Remove

Type `:rm` on a directory. Because it takes everything inside it, `req` always asks first:

![Removing a directory](../img/screens/14-remove-directory.png)

The red warning gives the full path and what will be lost (`2 files in 0 subdirectories`). Only `y` removes it; Enter
keeps it (`[y/N]`). Only directories inside the workspace can ever be removed, and never a symbolic link.

---

## 9. Run a single request from the shell

You do not need the menu to fire a request, which is handy in scripts and when you already know the file:

```sh
REQ_ENV=dev req run health.get.json
```

![req run](../img/screens/17-run.png)

`req run` prints the same response and timing profile as the menu and leaves you at the prompt. `REQ_ENV` chooses the
environment (`default` when it is not set). It exits with `0` whenever an HTTP response arrives, whatever its status,
and with `1` when the request is invalid or nothing came back.

Other commands outside the menu:

| Command | What it does |
|---|---|
| `req log` | follow the project's log of requests and responses from another terminal |
| `req --help` | usage and every setting and environment variable |
| `req --version` | the installed version |

---

## 10. Help and settings

### The help screen

Press `h` (or type `:h`) at any time for every key and command:

![The help screen](../img/screens/15-help.png)

It has three parts: **Keys** (navigation), **Commands** (everything after `:`) and **Outside the menu**
(`req log`, `req --help`). Any key closes it, so there is no line of hints taking space at the bottom of the screens.

### Settings

Type `:config` to see every setting, with its effective value, its default and what it does:

![The settings screen](../img/screens/16-settings.png)

The header shows the two files involved: the global one (`~/.req/config`) and the project's
(`~/.req/projects/shop-api/config`). To change one, write it with `key=value`:

```
:config time_stats=no          # for this project
:config -g time_stats=no       # for every project (global file)
```

| Setting | Default | What it does |
|---|---|---|
| `time_stats` | `yes` | show the timing profile after a request |
| `time_stat_total` | `yes` | show the total time line of that profile |
| `restore_cursor` | `yes` | reopen the menu where you left it |
| `log` | `no` | write requests and responses to the project's log |
| `log_request_limit` | `500` | lines kept in the log (`0`: no limit) |
| `max_redirects` | `10` | most redirects followed by a request that follows them |
| `config_manual` | `no` | edit requests in your editor with `:e` |

An unknown key or a wrong value is explained and nothing is written. `:flags` (or `req --help`) lists these and every
environment variable `req` reads, with what each one does.

---

## 11. Cheat sheet

| I want to... | Do this |
|---|---|
| start a project | `req init` |
| open the menu | `req` |
| move / open / go back | Up, Down / Enter / Esc or `q` |
| create a request | `:n` |
| see a request | Enter on it |
| run a request | Enter on its details |
| see the last response in full | `v` |
| edit a request | `:e` |
| duplicate a request | `:d` |
| copy a request or directory | `:cp` |
| remove a request or directory | `:rm` |
| create a directory | `:nd name` |
| rename a directory | `:ed name` |
| switch environment | `:env` or `:env name` |
| edit the variables | `:vars` |
| see or change settings | `:config` / `:config key=value` |
| turn the log on for the session | `:log yes` |
| show what is sent (verbose) | `:v yes` |
| all keys and commands | `h` or `:h` |
| run one file from the shell | `REQ_ENV=dev req run file.get.json` |
| quit | `q` at the root, or `:q` |
