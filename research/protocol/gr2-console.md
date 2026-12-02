# GR II: the `/_gr` console routes of firmware 3.00, as decompiled

Scope: `POST /_gr`, `GET /_gr/p`, `POST /_gr/shell`, and how `cors set` changes `Access-Control-Allow-Origin`. `POST /_gr` exposes whitelisted console commands and property access without HTTP authentication; `GET /_gr/p` lists property names, while `POST /_gr/shell` permits command execution only in development mode (§5). Ricoh's GR Remote uses the public console ([clients §2](gr2-clients.md#2-gr-remote-121)); GR WORLD and Image Sync never call it. The rest of the web API is in [GR II HTTP API](gr2-http-api.md). Static analysis on 2026-11-19, findings rechecked on 2026-11-21; no camera was contacted.

Sources: the main image of firmware 3.00 (`firmware/gr2_v300/b01firm8.payload.bin`, load address = offset + `0xa0020400`), the resource image `b01firm6.bin`, which holds the console's command list `A:/command.txt`, and GR Remote 1.2.1 (`work/gr-remote/`). Decompiler dumps are in `work/gr2/emu/emuG/`.

Labels: **[found]** = read in the code or data at the address given; **[inferred]** = reasoned from it; **[unknown]** = not settled statically.

C library functions identified in the image **[found]**: `FUN_a009fdfa` = `strcasecmp` and `FUN_a009fdcc` = `strncasecmp` (both fold with `FUN_a009ef70` = `tolower`), `FUN_a00a02e8` = `strcmp` (case-sensitive), `FUN_a009fc70` = `strtok`, `FUN_a009fc88` = `strchr`, `FUN_a009f854` = `strtol`, `FUN_a009f004` = `sprintf`, `FUN_a009fd80` = `strcpy`, `FUN_a009ff0c` = `strcat`, `FUN_a009fe38` = `strlen`.

## 1. `POST /_gr`

Route record `0xa033c2cc`: method POST, path `/_gr`, stub `FUN_a02bc90c`, parameter table `0xa038a2b4`, group 20 (`FUN_a02b4f66`). **[found]**

### 1.1 Parameters and the exactly-one rule **[found]**

Parameter table `0xa038a2b4` (24-byte records: name, required, parser, flag bit, destination, default):

| name | flag | handler mode |
|---|---|---|
| `cmd` | `0x10` | 0 |
| `pset` | `0x02` | 3 |
| `pget` | `0x01` | 1 |
| `rpget` | `0x20` | 2 |
| `mpget` | `0x04` | 5 |
| `mrpget` | `0x40` | 6 |
| `mpset` | `0x08` | 4 |

- All seven use the same parser `FUN_a02bc22c`: `strcpy` of the value into the one request string at `request + 0x1f` (`0xa074e47f`), result 0.
- The generic parser `FUN_a02bbde8` ([HTTP API §3.3](gr2-http-api.md#33-parameters)) decides what a value is: for each name it looks for the first `name=` in the body (`strncasecmp`, so `CMD=` works) and takes it only if it is at offset 0; otherwise it looks for the first `&name=` anywhere. The value runs to the next `&`, except for `cmd`, whose value is the whole rest of the body. A value longer than `0x1ff` bytes fails the request. There is no percent-decoding here: the body `cmd=mode refresh` carries a literal space.
- Stub `FUN_a02bc90c`: after parsing, the population count of the low 8 flag bits must be exactly 1, otherwise −1. So none, or two or more, of the seven names → 400.
- Consequences: `mpset=A 1` does not also count as `pset` (`pset=` is found at offset 1, not 0, and there is no `&pset=`); the same holds for `rpget`/`mrpget`/`mpget` versus `pget`. But a `cmd` value that contains `&pset=`, `&pget=`, `&rpget=`, `&mpget=`, `&mrpget=` or `&mpset=` sets a second flag and the request answers 400; so does `pset=X 1&cmd=y`.
- Unknown parameter names are ignored. For the six property forms the value stops at the first `&`.

Dispatch `FUN_a02b4f66` tests the flag bits (`cmd`, `pget`, `rpget`, `pset`, `mpget`, `mrpget`, `mpset`) and calls `FUN_a02c04a6(text, out, mode)` through the thunks `FUN_a02c0a30` (0), `FUN_a02c0a3a` (1 or 2), `FUN_a02c0a4c` (3), `FUN_a02c0a56` (5 or 6), `FUN_a02c0a68` (4). `out` is the connection's answer buffer (`conn + 0x28c`).

### 1.2 Answers at the HTTP level **[found]**

- Handler result ≠ −1: `FUN_a02bccee(conn, 1, strlen(out))`: the built JSON text with the standard JSON headers ([HTTP API §2.3](gr2-http-api.md#23-answer-headers)), `Content-Length` = its length, no line feed after the closing `}`.
- Handler result −1, or the stub's −1: the fixed text `{"errCode": 400,"errMsg": "Bad Request"}` + `\n` (`FUN_a02bcaee(conn, 5)`), HTTP status 200. When the handler fails (not the stub), the last-error word is set to 6000 (`DAT_a02b54a0` = `0x1770`).
- Built answers use the JSON builder of [HTTP API §3.5](gr2-http-api.md#35-built-answers): `{` `\n`, then each member as `"key" : value`, joined by `,\n`, then `\n}`. Integers print with `%d` (signed), short strings with `"%s"` into a 64-byte field (`FUN_a03155aa`; a null pointer prints `""`), long strings by reference (`FUN_a03155ea`, member type 7, printed `"` + text + `"`). Nothing is escaped.

### 1.3 Tokenising, common to all modes (`FUN_a02c04a6`) **[found]**

1. `strlen(text)` must be 1…`0x1ff`, else −1.
2. The text is copied to a static buffer (`0xa07511fd`) and split with `strtok(…, " ")`: only the space separates, runs of spaces collapse, leading and trailing spaces vanish. At most 33 tokens are kept; further tokens are silently dropped (the "33rd token contains a space" test can never be true after `strtok`). Zero tokens (a value of only spaces) → −1.
3. Property names are matched with `strcasecmp`; in answers they are printed upper-cased (ASCII `a`–`z` only). The upper-casing copy goes into a 64-byte buffer that is cleared with 64 bytes before each name, with no length check and no terminator of its own, and `mpget`/`mrpget` (buffer `0xa0751b48`) and `mpset` (buffer `0xa0751d92`) make it **before** the name is looked up. In both the `id` text being built follows at buffer + `0x40` (`0xa0751b88`, `0xa0751dd2`), so a name of 64 bytes or more overwrites that text and the `strcat` that appends the copy reads into the bytes it is writing (`FUN_a02c02e0`, `FUN_a02c04a6`). **[inferred]** A runaway copy, corrupting memory or stopping the camera. The 0x200 limit on the `id` text is tested before each copy and does not prevent this.

### 1.4 Name lookup for reads, `FUN_a02bfd64(name, &id, &index)` **[found]**

Tables are searched in this order; the first hit wins. Result = how the value prints.

| order | table | match | prints as |
|---|---|---|---|
| 1 | `0xa033d0a8` (`@` names), only if the token starts with `@` | whole token | 4: quoted text from the entry's formatter |
| 2 | `0xa033cd30` (68 enumerated, writable) | whole token | 1: quoted enum name |
| 3 | `0xa033c770` (10 enumerated, read-only) | whole token | 1: quoted enum name |
| 4 | `0xa033ca00` (50 ranged integers) | whole token | 0: integer |
| 5 | `0xa033c7c8` (70 integers, read-only) | whole token | 0: integer |
| 6 | `0xa033d048` (5 indexed enumerated) | `name:INDEX` (prefix, `:` and an index name of the entry's list) | 1, element `index` |
| 7 | `0xa033cf58` (9 indexed integers) | `name:INDEX` | 0, element `index` |
| – | none | | 6: failure |

The tables are in Appendix A. `lens_lock` is in tables 4 and 5; 4 wins, an integer either way.

### 1.5 `pget=<name>` and `rpget=<name>` (modes 1, 2; writer `FUN_a02c01ac`) **[found]**

- Exactly one token, else 400. Unknown name → 400.
- Value: `pget` reads with `FUN_a00e0e2e(id)` (the property's getter callback applies: the "evaluated" value); `rpget` reads with `FUN_a00e0e80(id)` (the stored value without the per-property callback). Indexed names read `FUN_a00e1158(id, index)` / `FUN_a00e1150(id, index)`. Type and spelling of the answer are the same for both.
- Members, in order: `errCode`, `errMsg`, `id` (the upper-cased token, short string), one member whose key is the upper-cased token, `retCode` (integer 0).
  - integer: `%d` of the 32-bit value (so `0xffffffff` prints `-1`). Special case, single `pget`/`rpget` only: a token starting `WB_COMP_BA` prints the low 16 bits sign-extended, `WB_COMP_MG` the high 16 bits (arithmetic shift).
  - enumerated: `"NAME"` from `FUN_a00ddb0a(id, value)` = the first entry with that value in the property's enum group (Appendix B); a value with no entry prints `""`. (`(TEXT-NOT-READY)` if the name map is not initialised, string at `0xa00ddd08`.)
  - `@` name: `"text"` from the formatter; `""` if none.

```
{\n"errCode" : 200,\n"errMsg" : "OK",\n"id" : "BATTERY_LEVEL",\n"BATTERY_LEVEL" : "BATTERY_LEVEL_FULL",\n"retCode" : 0\n}
{\n"errCode" : 200,\n"errMsg" : "OK",\n"id" : "LENS_LOCK",\n"LENS_LOCK" : 0,\n"retCode" : 0\n}
```

### 1.6 `mpget=<n1> <n2> …` and `mrpget=…` (modes 5, 6; `FUN_a02c02e0`) **[found]**

- 1 to 33 names. First the `id` text is built: the upper-cased names joined by one space (fails with 400 if it would exceed `0x200` bytes). Then each name is looked up in request order; any unknown name → 400 for the whole request (nothing was changed, these are reads).
- Members: `errCode`, `errMsg`, `id` (long string: all names), then one member per name in request order (key = upper-cased token; integer `%d`, enum `"NAME"`, `@` text), then `retCode` (0). A name given twice gives two members with the same key.
- No `WB_COMP_BA`/`WB_COMP_MG` splitting here: the whole 32-bit element prints.
- `mrpget` reads the stored values (`FUN_a00e0e80` / `FUN_a00e1150`), `mpget` the evaluated ones.

What GR Remote gets at connect and on its Utilities page (values are examples):

```
{\n"errCode" : 200,\n"errMsg" : "OK",\n"id" : "LENS_LOCK AF_LEVER",\n"LENS_LOCK" : 0,\n"AF_LEVER" : 0,\n"retCode" : 0\n}
{\n"errCode" : 200,\n"errMsg" : "OK",\n"id" : "BATTERY_LEVEL REMAINING_MEDIA_SIZE_H REMAINING_MEDIA_SIZE_L TOTAL_MEDIA_SIZE_H TOTAL_MEDIA_SIZE_L",\n"BATTERY_LEVEL" : "BATTERY_LEVEL_FULL",\n"REMAINING_MEDIA_SIZE_H" : 3,\n"REMAINING_MEDIA_SIZE_L" : -1610612736,\n"TOTAL_MEDIA_SIZE_H" : 7,\n"TOTAL_MEDIA_SIZE_L" : 1073741824,\n"retCode" : 0\n}
```

`…_SIZE_L` is printed with `%d`, so a low half ≥ 2³¹ is negative **[found]**; GR Remote computes `((H << 12) | (L >>> 20)) / 1024` GB (`gr-remote.js:2161-2189`), which treats `H:L` as a 64-bit byte count and is indifferent to the sign of `L` **[inferred: unit = bytes]**.

### 1.7 Name and value check for writes, `FUN_a02bff1e(name, value, &id, &index)` **[found]**

| order | table | value check | result |
|---|---|---|---|
| 1 | `@` names (token starts with `@`) | none here | 5 |
| 2 | `0xa033cd30` enumerated | the value must contain at least one byte greater than `0x30` (`'0'`); an empty value, `0`, `00`, `-0`… fail (`cmp #0x30; bhi` at `0xa02bfffc`) | 3, or 6 |
| 3 | `0xa033ca00` ranged integers | min ≤ `strtol(value, 0, 10)` ≤ max (so `abc` = 0, `5x` = 5) | 2, or 6 |
| 4 | `0xa033d048` indexed enumerated (`name:INDEX`) | as row 2 | 3, or 6 |
| 5 | `0xa033cf58` indexed integers (`name:INDEX`) | as row 3, with the range of the **first row of the table whose base id equals the matched one**: after the name match the code searches the table again by id (`FUN_a02bff1e`, block at `LAB_a02c00de`). Only `wb_comp_ba`, `wb_comp_mg` and `wb_comp` share an id (`0xff`), so `wb_comp:INDEX` is checked against −8…8 (the range of `wb_comp_ba`), not its own row's full 32-bit range: `pset=WB_COMP:WB_MODE_DAYLIGHT 100` answers 400 and writes nothing | 2, or 6 |
| – | none | | 6 |

The read-only tables `0xa033c770` and `0xa033c7c8` are **not** searched: writing `battery_level`, `af_lever`, `remaining_media_size_h`… fails exactly like an unknown name.

### 1.8 `pset=<name> <value>` (mode 3) **[found]**

- Exactly two tokens, else 400. Check of §1.7 fails (unknown name, read-only name, value check) → 400, nothing changed.
- Otherwise a shell line is composed and run with `FUN_a002a274` (§2.1):
  - plain name (results 2 and 3): `pset <name> <value>`, both tokens as the client wrote them. The shell then applies its own quoting/escape lexer: `pset=LENS_LOCK "1"` stores 1, although the preceding decimal web check saw zero;
  - `@` name: `pset <id> <n>` with `n` from the entry's parser (0 if no entry). Unrecognised text returns `0x00a98ac7` (11111111), passed to the shell unchecked (`0xa02c0720`); for example, `pset=@av garbage` stores 11111111 in `PROPID_AV` and returns `retCode` 0. The same conversion applies to `mpset` (`0xa02c0912`; Appendix A.5);
  - indexed: `pset <id> <index> <value>`; for tokens starting `wb_comp_ba` / `wb_comp_mg`, decimal `strtol(value, 0, 10)` replaces the low / high 16 bits of the raw stored element before forming `pset <id> <index> <merged>` (`FUN_a02c04a6`). Thus `+5` is 5 and a nonnumeric token is zero, not an enum lookup.
- What the shell's `pset` does with it (`FUN_a00e12a2`, entry `0xa00e12a3` in `command.txt`):
  - 3 or 4 arguments, else it prints its usage and returns −1.
  - property: all digits → that id (must be < 899); otherwise the name is looked up with `FUN_a00ddad6` (`strcasecmp` against `PROPID_<NAME>` or `<NAME>`). All 198 ordinary names of Appendix A.1–A.4 resolve to their listed ids; this does not include `@` spellings or indexed aliases such as `wb_comp_ba` / `wb_comp_mg` (both map to `PROPID_WB_COMP`, id `0xff`, in the web layer). No match → prints `propID error!`, returns −1.
  - value: if its first character is a letter (ctype mask `0x98`), it is an enum name looked up with `FUN_a00f2392` in **all** 113 groups (not only the property's own), case-insensitively; not found → prints `value error!`, returns −1. Otherwise `FUN_a002a430` takes an optional `-`, then `0x` hex, `0b` binary, leading-zero shift/OR, or decimal. The leading-zero branch is not strict octal: every suffix byte contributes `(value << 3) | (byte - '0')`, with 32-bit wrapping and no digit validation or case folding. `08` becomes 8, `018` becomes 8, `0A` becomes 17 and `0a` becomes 49. Other branches stop at an invalid digit; leading `+` produces zero.
  - with 4 arguments, argv[2] is the index and argv[3] the value. The index uses the same global enum-name lookup or numeric converter; an unknown index name prints `SA index error!` and returns −1. `FUN_a00e1160(id, index, value)` (call at `0xa00e13aa`) obtains the array's element size/count, asserts on an invalid array or out-of-bounds index, reads the array, replaces that element and writes the array back. With 3 arguments, argv[2] is the value and `FUN_a00e0c94(id, value)` stores the scalar (call at `0xa00e13da`). Neither path checks value range or enum membership. If the setter completes, the shell returns 0; no `retStr` is set.
- Answer (`FUN_a02c01ac` with type 2, 3 or 5, which match none of its value branches): `errCode`, `errMsg`, `id` (upper-cased name), `retCode` = the shell's result. **There is no member with the value.**

```
{\n"errCode" : 200,\n"errMsg" : "OK",\n"id" : "SELFTIMER",\n"retCode" : 0\n}
```

Outcomes:

| request | answer | effect |
|---|---|---|
| `pset=WB WB_MODE_DAYLIGHT` | 200, `retCode` 0 | `WB` := 2 |
| `pset=wb 2` | 200, `id` `WB`, `retCode` 0 | `WB` := 2 (a number is accepted for an enumerated property) |
| `pset=WB NO_SUCH_NAME` | **200**, `"retCode" : -1` | nothing (shell: value error) |
| `pset=WB FLASH_MODE_ON` | 200, `retCode` 0 | `WB` := 3 (names are global) |
| `pset=FLASH 0` | **400** | nothing (no byte above `'0'`) |
| `pset=FLASH FLASH_MODE_OFF` | 200, `retCode` 0 | `FLASH` := 0 |
| `pset=FLASH 0x0`, `pset=FLASH 0b0` | 200, `retCode` 0 | `FLASH` := 0 (`x` / `b` passes the web check; the shell converts the number) |
| `pset=LENS_LOCK 1`, `pset=LENS_LOCK 0` | 200, `retCode` 0 | set |
| `pset=LENS_LOCK 2`, `pset=SELF_INTVL 11` | 400 | nothing (range) |
| `pset=SELF_INTVL 010` | 200, `retCode` 0 | `SELF_INTVL` := 8 (web check reads decimal 10, the shell reads octal) |
| `pset=LENS_LOCK x` | 200, `"retCode" : -1` | nothing (`strtol` = 0 passes the range, the shell rejects the name `x`) |
| `pset=BATTERY_LEVEL 1`, `pset=NOPE 1` | 400 | nothing |
| `pset=WB` , `pset=WB 1 2` | 400 | nothing |

### 1.9 `mpset=<n1> <v1> <n2> <v2> …` (mode 4) **[found]**

- The token count must be even (and at least 2), else 400.
- The `id` text (upper-cased names joined by one space, limit `0x200`) is built first. Then, pair by pair in order: check (§1.7), compose the shell line as in §1.8, run it. **A failing check at pair k answers 400 but the pairs before it have already been applied.** The shell results of the individual lines are discarded.
- Answer: `errCode`, `errMsg`, `id` (long string), `retCode` (always 0). No value members.

```
{\n"errCode" : 200,\n"errMsg" : "OK",\n"id" : "WB FLASH",\n"retCode" : 0\n}
```

**`PICT_QUALITY` does not exist as a `/_gr` name in firmware 3.00** (it is in none of the tables of Appendix A; `PROPID_PICT_QUALITY` = `0x1b` exists only for the shell). GR Remote's Image Size options send `pset=PICT_SIZE … ` + `pset=PICT_QUALITY …`, merged by "Transmit" into one `mpset=`: every pair before `PICT_QUALITY` is applied (including `PICT_SIZE`), then the request answers fixed JSON 400 under HTTP 200 and the pairs after it are not applied. GR Remote rejects that individual request, but continues its queue; Transmit's returned promise need not reject if an earlier request already resolved it (§6). A single `pset=PICT_QUALITY IMAGE_QUALITY_FINE` answers 400.

---

## 2. `cmd=<text>` (mode 0)

### 2.1 Whitelist, rebuild, run, answer (`FUN_a02c04a6`) **[found]**

1. Tokenise (§1.3).
2. Accept if token 1 equals (`strcasecmp`) one of the **53** words of table `0xa038a488` (`0xa038a488`…`0xa038a558`, a zero word at `0xa038a55c`), or, with at least two tokens, if `sprintf("%s %s", token1, token2)` equals one of the **17** entries of table `0xa038a560` (…`0xa038a5a0`, zero at `0xa038a5a4`). Otherwise −1 → the fixed 400 text. Nothing is run. The `sprintf` target is a 64-byte stack buffer (cleared with `0x40` bytes) and is written, unbounded, for every first token that is not a single word of the table; two tokens of more than 62 bytes together overflow it **[inferred: stack corruption]**.
3. The command line is rebuilt as the kept tokens joined by single spaces (`0xa0751647`).
4. The `cmd` member is that line with every `\` and `"` replaced by a space (byte-by-byte copy into `0xa0751948`; only the first `0x101` bytes of that buffer are cleared and no terminator is written, so a line longer than 256 characters can be followed by stale bytes). GR Remote's predefined commands are short, but its Manual Command input has no `maxlength` and submits without truncation (`work/gr-remote/index.html:1012–1013`, `js/gr-remote.js:2443–2450`, `gr/js/gr-app.js:82–161`, `gr/js/grist.js:567–600`). For example, `gprint 3 5 "` + 270 ASCII letters + `"` is a 283-byte command and a 287-byte body: it passes the whitelist and HTTP size limit and reaches this copy.
5. `retCode` = `FUN_a002a274(line)`: the shell (`zShell.c`) runs the line synchronously in the web API task and returns the command function's result, printed `%d`.
6. `retStr`: `FUN_a002a718` copies the shell's return-string buffer (`0xa05fc320`, at most 255 characters) when its validity flag is set by `FUN_a002a6f8`. `FUN_a0029c90` clears the flag only when it invokes a matching command handler: a command-table miss preserves the preceding string, and reading it does not clear it. A dispatched handler that sets no string returns `""`. This is **not** console output: usage/debug prints are separate.

Members in order: `errCode`, `errMsg`, `cmd`, `retCode`, `retStr`:

```
{\n"errCode" : 200,\n"errMsg" : "OK",\n"cmd" : "mode refresh",\n"retCode" : 0,\n"retStr" : ""\n}
```

Table `0xa038a488` (53 words), in order:

`brl` `bdial` `bwide` `btele` `bup` `bdown` `bleft` `bright` `bok` `bplay` `btrash` `bdisp` `bpwr` `badjleft` `badjright` `badjok` `bjogleft` `bjogright` `beffect` `baf` `bpopup` `bafc` `bafl` `bnull` `gfill` `gpen` `gprint` `gline` `grect` `greset` `mode` `sleep` `shutdown` `restart` `pmlock` `gdlock` `uilock` `acclock` `slideshow` `intvlshot` `intvlcomp` `myedit` `led` `eshutter` `imgpfx` `efcset` `wbcorset` `nrset` `mycmtx` `tagfix` `exui` `cors` `mysetting`

Table `0xa038a560` (17 pairs), in order:

`reset camera`, `reset shooting`, `reset custom`, `reset network`, `button lock`, `audio record`, `audio play`, `audio resplay`, `audio volume`, `audio select`, `audio resvolume`, `audio mute`, `lcd mode`, `lcd bmode`, `lcd bright`, `lcd backlight`, `lcd sleep`

Not allowed, hence 400: `reset all`, `pset`, `pget`, `mpset`, `button scan`, `lcd test`, `lcd write`, `reboot`, and everything else of the shell's 900-odd commands.

### 2.2 The shell **[found]**, with one **[inferred]**

- `FUN_a0029c90` splits the line again: tokens at spaces, `'…'` or `"…"` groups one token with the quotes removed, at most 33 tokens, the line ends at CR or LF outside quotes. Inside quotes, `\x`/`\X` converts the next two bytes with `strtol(base 16)`, masks to `0xff`, then replaces zero by a space. This is prefix parsing, not a strict two-hex-digit check: `\x1z` yields byte `0x01`, `\x-1` yields `0xff`. The command is the list entry whose name equals token 1 (`strncasecmp`, 32 bytes). Not found → prints `error`, result −1.
- An unmatched quote is accepted. A terminal `\x1` consumes the available `1` plus the terminating NUL and yields byte 1; bare terminal `\x` yields a space. A terminal backslash is consumed without adding a character. Thus `cmd=mysetting setname "A\x1` fails the name whitelist, rather than storing `Ax1` (`FUN_a0029c90`, `FUN_a0314d16`).
- The command list = 97 built-in records (table at `*0xa002a180`, `ctab.txt`) + the 825 records of `A:/command.txt` (45-byte text records `name … ,0xADDRESS`, at offset `0x6dfa00` of `b01firm6.bin`), loaded by `FUN_a0029ff8` unless a boot flag (`FUN_a0040d5e`) is set. Every whitelisted word is in `command.txt` (`eshutter` as `EShutter`); none is built in. **[inferred]** a retail camera loads the file: GR Remote depends on `retCode == 0` from `cors set`.
- Helpers: `FUN_a002a310` = on/off (`on…` → 1, `off…` → 0, else −1), `FUN_a002a354` = start/stop (`start…` → 1, `stop…` → 0, else −1); both fold case and compare only a prefix (`onx` counts as `on`). `FUN_a0044866` / `FUN_a002a430` share the numeric branches and unchecked leading-zero behavior in §1.8, with one exception: after the optional `-`, a leading `$` makes `FUN_a0044866` return the address of the text that follows it, without the sign (`emu/emuG/cmdtxt.c`). So `lcd bright $x` gets a pointer value as its number, which a range check then refuses.
- `FUN_a00361e0(id, arg, tick)` posts a system message. `FUN_a00e0c94(id, v)` sets a property, `FUN_a00e0e2e(id)` reads one.
- `FUN_a00c7c2c(mode)` = request a system-mode change: if `mode` is 6 (`SYSTEM_MODE_SHOOTING`) and `PROPID_LENS_LOCK` (`0x257`) is non-zero it returns −1 at once; otherwise it posts message `0x10c` with the mode and waits up to 10000 ms (`DAT_a00c7e84`) for the system task's acknowledgement, returning the wait's result (0 when acknowledged **[inferred]**). System modes (enum group 0): 1 `POWER_ON`, 2 `POWER_OFF`, 3 `SLEEP`, 4 `MENU`, 5 `EDIT`, 6 `SHOOTING`, 7 `PLAYBACK`, 8 `QUICK_VIEW`, 9 `MOVIE`, 10 `STORAGE`.

### 2.3 Buttons and dials **[found]**

Every `b…` command posts key messages `FUN_a00361e0(key, state, now)`; each returns 0 unless noted, and sets no `retStr`. With arguments, **each argument is one state**, posted in order with no delay; an argument is a number (`FUN_a0044866`). The key codes are also the sources of the read-only properties of the same name (`pget rl`, `dial`, `key_wide`… read the state of that key; definition table `0xa0122a7c`).

| command | key | property | no argument | with arguments |
|---|---|---|---|---|
| `brl` (`FUN_a00d9674`) | `0x2101` | `RL` | states 1, 2, 1, 0 | each argument a state |
| `bdial` (`FUN_a00d951e`) | `0x2102` | `DIAL` | **returns 1**, nothing posted | first argument only, see below |
| `bwide` | `0x2103` | `KEY_WIDE` | 1, 0 | each argument |
| `btele` | `0x2104` | `KEY_TELE` | 1, 0 | each argument |
| `bup` | `0x2106` | `KEY_UP` | 1, 0 | each argument |
| `bdown` | `0x2107` | `KEY_DOWN` | 1, 0 | each argument |
| `bleft` | `0x2108` | `KEY_LEFT` | 1, 0 | each argument |
| `bright` | `0x2109` | `KEY_RIGHT` | 1, 0 | each argument |
| `bok` | `0x210a` | `KEY_OK` | 1, 0 | each argument |
| `bnull` | `0x210b` | `KEY_NULL` | 1, 0 | each argument |
| `bplay` | `0x210c` | `KEY_PLAY` | 1, 0 | each argument |
| `btrash` | `0x210e` | `KEY_TRASH` | 1, 0 | each argument |
| `bdisp` | `0x210f` | `KEY_DISP` | 1, 0 | each argument |
| `bpwr` | `0x2114` | `KEY_POWER` | 1, 0 | each argument |
| `badjleft` | `0x2115` | `ADJ_LEFT` | 1, 0 | each argument |
| `badjright` | `0x2116` | `ADJ_RIGHT` | 1, 0 | each argument |
| `badjok` | `0x2117` | `ADJ_OK` | 1, 0 | each argument |
| `bjogleft` | `0x2118` | `JOG_LEFT` | one message, state 1 | **first argument only**, one message |
| `bjogright` | `0x2119` | `JOG_RIGHT` | one message, state 1 | first argument only |
| `baf` | `0x211f` | `KEY_AF` | 1, 0 | each argument |
| `bafc` | `0x2120` | `AF_LEVER` | one message, state 1; arguments ignored | |
| `bafl` | `0x2120` | `AF_LEVER` | one message, state 0; arguments ignored | |
| `beffect` | `0x2121` | `KEY_EFFECT` | 1, 0 | each argument |
| `bpopup` | `0x2201` | `SW_POPUP` | one message, state 1 | first argument only |

- `bdial <pos>`: if the argument starts with a letter it is compared (`strncasecmp`, whole word) with `AUTO` 0, `P` 1, `AV` 2, `TV` 3, `TAV` 4, `M` 5, `MY1` 6, `MY2` 7, `MY3` 8, `MOVIE` 9 and the matching position is posted as the state of key `0x2102`; an unknown word posts nothing and still returns 0. A number is posted as is.
- Shutter release states: 0 released, 1 half-pressed, 2 fully pressed **[inferred from the default sequence 1, 2, 1, 0 and the property name]**. So `brl 2 1` = full press then back to half (the picture is taken, the half-press is kept), `brl 0 1 2` = release, half, full (held), `brl 0` = release, bare `brl` = one complete click.
- GR Remote's hold-repeat suffix ` 1 0 1 0` therefore posts press, release, press, release; ` 2` on `bjogleft`/`bjogright` posts one message with state 2 (**[inferred]** two detents).
- `bnull` is a real key message (`KEY_NULL`), press and release. What the camera binds to it is **[unknown]**; **[inferred]** nothing, it counts as user activity.
- What the system does with a key message (a mode change for the dial, AF and capture for the release, the Wi-Fi toggle for a held Effect button) is in the key handlers, not in the console; by name: `bdial M` = mode dial at M, `brl` states = the shutter button, `baf 1`/`baf 0` = AF button down/up, `bafc`/`bafl` = AF lever at C-AF (`AF_LEVER` reads 1) / AFL (0), `beffect` = Effect button, `bpwr` = power button **[inferred from the names]**.

Answers GR Remote gets:

```
{\n"errCode" : 200,\n"errMsg" : "OK",\n"cmd" : "bdial M",\n"retCode" : 0,\n"retStr" : ""\n}
{\n"errCode" : 200,\n"errMsg" : "OK",\n"cmd" : "brl 0 1 2",\n"retCode" : 0,\n"retStr" : ""\n}
{\n"errCode" : 200,\n"errMsg" : "OK",\n"cmd" : "bup 1 0 1 0",\n"retCode" : 0,\n"retStr" : ""\n}
```

### 2.4 The other commands GR Remote sends **[found]** unless tagged

`retStr` is `""` for all of them except `cors get`. "usage" means the command prints its usage to the debug console and returns the value shown.

| command | function | what it does | `retCode` |
|---|---|---|---|
| `mode refresh` | `FUN_a00c666c` | `FUN_a00c7c2c(current SYSTEM_MODE)`: re-enters the current system mode (posts `0x10c` with it and waits). **[inferred]** the UI re-reads the properties just written | the wait's result (0 on acknowledgement **[inferred]**), or **−1 immediately in shooting mode while `LENS_LOCK` ≠ 0** |
| `mode <NAME>` | same | `NAME` = a system-mode name without `SYSTEM_MODE_`, restricted to values 1…10 (`SHOOTING`, `PLAYBACK`, `STORAGE`, `MENU`, `SLEEP`, `POWER_OFF`…, case-insensitive): `FUN_a00c7c2c(that mode)`. `UNDEFINED` (0) and `COUNT` (11) take the usage/current-mode path | result of the mode change |
| `mode`, `mode <other>` | same | usage | **the current system-mode number** (e.g. 6) |
| `sleep` | `FUN_a00c670e` | posts `0x10c` arg 3 (`SLEEP`), then `0x113` arg 0; does not wait | 0 |
| `shutdown` | `FUN_a00c672e` | posts `0x10c` arg 2 (`POWER_OFF`); does not wait | 0 |
| `restart [n]` | `FUN_a00c6742` | `PROPID_AUTO_POWER_ON` (`0x22f`) := n (default 1; `restart 900` → 900), `FUN_a003eac0(PROPID_WIFI == 1)`, then posts `0x10c` arg 2. **[inferred]** power off, power on again after n seconds, Wi-Fi restored if it was on | 0 |
| `reset camera` / `shooting` / `custom` / `network` | `FUN_a00c677e` | unless the system mode is 4 (`MENU`) or 10 (`STORAGE`): `FUN_a00c7c2c(3)` first (non-zero result → returned, no reset). Then posts the reset message, `0x348` / `0x34a` / `0x349` / `0x34b`, then `FUN_a00c7c2c(current mode)` | first mode-change failure, otherwise result of the last mode change; not unconditionally 0 |
| `reset`, `reset <other>` | shell only: `FUN_a00c677e` | bare/unknown reset prints usage and returns 1 in the shell (`reset all` instead posts `0x347`). **None is admitted by `cmd=`**: only the four reset pairs above are whitelisted (§2.1) | `cmd=reset` and unlisted pairs receive fixed JSON 400 under HTTP 200, with no `retCode` |
| `uilock on [seconds]`, `uilock off` | `FUN_a00c9834` | stops any existing timer, then sets UI-lock flag (`0xa06bb000 + 0x30`) := 1 / 0. With `on <n>`, only a nonnegative signed result from `FUN_a002a430` starts the one-shot timer with `n * 1000` milliseconds (callback `0xa00c982e`, **[inferred]** unlocks). Omitted or negative timeout, including `on -1`, leaves the UI locked without an unlock timer. **[inferred]** the camera ignores its own keys while set | 0, including a negative timeout; bad or missing on/off argument −1 |
| `acclock on`, `acclock off` | `FUN_a00cb72a` | "lock accsensor": `on` freezes the accelerometer feed (enable flag `0xa06bb5cc + 0x54` := 0) and posts fixed readings: `0xa307` = 0, `0xa308` = 0, `0xa306` = 1; `off` re-enables it. This is **not** the lens lock | 0; bad or missing argument −1 |
| `lcd sleep on`, `lcd sleep off` | `FUN_a00ce49a` | exactly 3 tokens; the words are compared with `strcmp` (lower case only). `on` → `FUN_a00ce358(0)` (display off), `off` → `FUN_a00ce358(1)` (display on) | 0; else usage, −1 |
| `audio mute on`, `audio mute off` | `FUN_a00d569c` | exactly 3 tokens; mute flag (`0xa0120ea0 + 0x18`) := 1 / 0. Refused when the audio driver flag (`0xa0120ea0 + 8`) is 0 (**[inferred]** never on a running camera) | 0; wrong word, token count or driver down: usage, −1 |
| `audio resplay <ch> <res> [vol]` | same | 4 or 5 tokens; `ch` 0 or 1, `res` 0…10; `vol` is converted, narrowed to a signed 8-bit value and refused only when that value is above 3: `256`, `255` and `128` pass 0, −1 and −128 to `FUN_a00d5370`. Omission also passes −1, which selects the configured per-channel/per-resource volume in `FUN_a00d3f72`; mute/output state also affects playback. Other negative values are not validated as supported volume indices. Requests playback of resource `res`; resources 7, 8, 9 are requested 8, 16, 5 times with 125, 60, 120 ms pauses (the request blocks meanwhile). GR Remote sends `audio resplay 0 1 3` | 0 after valid shell arguments, even if the playback helper fails (for example, driver not ready); 0 does not establish that sound played. Bad arguments: usage, −1 |
| `led start <type>`, `led stop <type>`, `led blink <type> …`, `led on <type>`, `led off <type>` | `FUN_a00d37a8` | at least 3 tokens, words compared with `strcmp` (literals at `0xa00d3860`, `0xa00d3868`, `0xa00d3870`, `0xa00d39cc`, `0xa00d39d0`). `start` → `FUN_a00d34c0(type)`, `stop` → `FUN_a00d367a(type)`, `on`/`off` → `FUN_a00d3708(type, 1 / 0)`; `blink` takes 3 to 6 tokens (`FUN_a00d3548` with 6) and prints its usage for any other count. `type` is converted with `FUN_a0044866` and cut to a byte, so `led on 256` is type 0; a byte above 5 hits an assertion. GR Remote sends `led on 1` and `led off 1`, **[inferred]** the AF auxiliary light | 0 for `start`, `stop`, `on`, `off` and every `blink`, including its usage case; fewer than 3 tokens or another word: usage, −1 |
| `intvlshot start` | `FUN_a00c6c1c` | `FUN_a00c7c2c(current mode)` (non-zero → returned); waits up to 3000 ms for a UI-busy flag; posts `0x319`; then waits up to 1000 ms for `PROPID_SHOOTING_CONTEXT` (`0x2be`) = 2 (`SHOOTING_CTX_INTVL_SHOT`) | mode-change failure (including −1 in shooting mode with `LENS_LOCK` ≠ 0), otherwise 0 |
| `intvlshot stop` | same | posts `0x31a`; waits up to 1000 ms for context 0 | 0; other argument −1 |
| `intvlcomp start` / `stop` | `FUN_a00c6ca6` | as above with `0x31b` / `0x31c` and context 1 (`SHOOTING_CTX_INTVL_COMP`) / 0 | start propagates mode-change failure; otherwise 0; other argument −1 |
| `slideshow start` / `stop` | `FUN_a00c6be8` | `FUN_a00c7c2c(7)` (to `PLAYBACK`); if 0, posts `0x336` / `0x337` | result of the mode change, not unconditionally 0; other argument −1 |
| `cors genpasscode` | `FUN_a0314754` | `PROPID_SECURITY_CODE` (`0x262`) := a pseudo-random number from the tick counter, reduced with a signed `% 10000` (`FUN_a00affe8`: −9999…9999). The Wi-Fi Information renderer `FUN_a03b95e8` calls `FUN_a03a3d38`, which narrows this property to signed 16 bits, clears the output, and formats only nonnegative values with `%04d` (literal `0xa03a40e0`). Generated 0…9999 are four zero-padded digits; negative values, including cleared −1, yield empty text | 0 |
| `cors clrpasscode` | same | `0x262` := −1 | 0 |
| `cors get Access-Control-Allow-Origin` | same | exactly 3 tokens, header name case-insensitive: `retStr` := the string property `PROPID_WEB_ALLOW_ORIGIN` (`0x263`, at most 255 characters) | 0 |
| `cors set Access-Control-Allow-Origin <value> <passcode>` | same | §4 | 0 accepted, −1 refused |
| any other `cors …` | same | usage | −1 |

`cors get` answer on a camera with the default origin:

```
{\n"errCode" : 200,\n"errMsg" : "OK",\n"cmd" : "cors get Access-Control-Allow-Origin",\n"retCode" : 0,\n"retStr" : "http://www.ricoh-imaging.co.jp"\n}
```

### 2.5 Whitelisted commands without preset GR Remote controls (Manual Command can send them) **[found]**

| command | result |
|---|---|
| `pmlock on` / `off` (`FUN_a00c698a`) | posts `0x363` / `0x364`, 0; else usage, **1**. The PM-lock predicate cancels/inhibits idle sleep and auto-power-off timers; unlock re-evaluates them (`FUN_a00e4ade`, `FUN_a00e4baa`). Explicit power-off remains possible |
| `gdlock on` / `off` (`FUN_a0394adc`, "graphics draw lock") | 0; else −1 |
| `button lock on` / `off` (`FUN_a00c9738`) | flag `0xa06bb000 + 0x2c` := (`off`), 0; else −1 |
| `gfill [color]`, `gpen [fore] [back]`, `gprint x y text`, `gline x1 y1 x2 y2`, `grect x1 y1 x2 y2` | draw on the screen; 0, wrong argument count −1. GR Remote's "Manual Command" example `gprint 3 5 "BE YOUR EYES"` is echoed as `"cmd" : "gprint 3 5  BE YOUR EYES "` |
| `greset` (`FUN_a05a6406`) | calls the two graphics reset helpers without looking at the argument count, so extra arguments are ignored; always 0 |
| `myedit begin <my0…my3\|box1…box6>`, `revert`, `commit`, `end` (`FUN_a00c6d32`) | posts `0x365`…`0x368`; 0, else −1 |
| `mysetting getname <id>` / `setname <name>` (`FUN_a0314d16`) | `getname` sets `retStr` to the stored name as ASCII (`""` if empty); encountering any 16-bit character above `0x7f` instead returns the literal `"$"`, discarding any copied prefix. These reads return 0; invalid selectors or argument counts return −1. `setname` separately validates its character set and length; 0 on success, else −1 |
| `eshutter on` / anything (`FUN_a016b6a6`, listed as `EShutter`) | exactly 2 tokens: 0; else −1 |
| `imgpfx XX`, `efcset …`, `wbcorset …`, `nrset …`, `mycmtx …`, `tagfix …`, `exui on\|off` | 0 on success; on a usage error −1 **and** `retStr` = a usage text containing backslashes (for `imgpfx`: `Usage:: imgpfx XX\ ex) imgpfx AB`, string at `0xa029f9bc`), which makes the JSON invalid. For an effect whose colour type is 4, `efcset`'s colour word `bw` stores toning value 6 (`TONING_EFFECT_MONO`, enum group 37), `sepia` 1 and `color` 7: `FUN_a0314e54` sets `r6` to 2, branches to the type-1 and type-2 tests, then sets `r6` to 6 at `0xa0314fce` before the type-3 and type-4 tests, and `bw` stores `r6` (`0xa03151ba`); the decompiled text shows 2 because both paths share one variable |
| `audio record\|play\|volume\|select\|resvolume …`, `lcd mode\|bmode\|bright\|backlight …` | driver controls; 0 or −1 |

### 2.6 PCM record/play **[found]**

`FUN_a00d569c` accepts `audio record <ch> <path> <seconds> [delay]` and `audio play <ch> <path> <seconds> [delay]`, with exactly five or six shell tokens. The command does not enforce driver readiness or propagate setup/start errors. Channels 0/1 pass shell validation, but recording channel 1 later asserts in `Audio_RecInit`; playback supports both.

- Fixed PCM: 32000 Hz, stereo, two bytes per sample, three `0x1f400`-byte buffers (one second each).
- Record deletes the named file (`FUN_a002e5fa`) before creating/opening it with flags `0x109`, waits the setup delay, then waits one second and writes one chunk for every requested second. Zero seconds still deletes and opens the file. Omitted delay is the driver word at `0xa06bc178` plus 100 ms; that word's startup value is **[unknown]**.
- Play opens an existing file, prefetches three chunks, then waits/reads one chunk per requested second. Omitted setup delay is 1 ms. EOF/short reads do not shorten the requested duration.
- Duration uses the shell number converter and unsigned loop comparisons. Explicit setup delay also uses that converter, but `FUN_a0068ea0` rejects a delay above `0x7fffffff` with `0xffffffef`; `FUN_a0026836` asserts on the negative result. Thus delay `-1` reaches an RTOS assertion, not a long unsigned wait or an ordinary shell −1.
- Bad argument count/channel or file-open failure takes the usage/−1 path. The inline record initializer skips setup when the ready word is zero, and the handler ignores the results of record start `FUN_a00d4edc`, playback setup `FUN_a00d4bb6` and playback start `FUN_a00d51c6`, including driver-not-ready −1. It can still perform timed file I/O, call stop/close/free and return its unchanged result 0; this does not establish that valid audio was captured or played.

---

## 3. `GET /_gr/p` **[found]**

Route record `0xa033c2b4` (no parameter table), group 22, `FUN_a02b50dc` → `FUN_a02c0ce2`. Plain string concatenation, no JSON builder:

```
{\n"errCode": 200,\n"errMsg": "OK",\n"p":"<table 0xa033c770 names>,␠<table 0xa033c7c8 names>,␠<table 0xa033cd30 names>,␠<table 0xa033ca00 names>,END"}\n
```

Every name is followed by `,`; after each of the first three tables one space is added (so `…zoom_running_status, 3a_status,…`, `…pb_pict_cur_index, adj_btn_1,…`, `…nd_filter, fn_btn_disp,…`); after the fourth comes `END"}` and a line feed. Note the spelling `"errCode": 200` (no space before the colon), unlike built answers. The answer is generated, not stored whole: reconstructing it from the four name tables, the envelope literals and the serializer gives 2716 bytes (198 names: 10 + 70 + 68 + 50; `lens_lock` appears twice), which do not occur as one literal in the image but match byte for byte the stored isolated-firmware oracle answer (`work/gr2/oracle/goldens.json`, `t8-gr-p`; not a hardware capture). It is sent as JSON with `Content-Length:2716`.

It is not the complete list of what `pget` accepts: the `@` names and the indexed `name:INDEX` names (Appendix A.5) are not in it.

---

## 4. `cors set` and `Access-Control-Allow-Origin`

- **[found]** Web API header writer (`FUN_a02bb31a`): for every JSON or media-file answer it builds, and the routed OPTIONS answers for `/v1/params/camera` and `/v1/params/device`, if the flag at `0xa0389de8` is 0 the line is `Access-Control-Allow-Origin: *\r\n`; otherwise `FUN_a00e0ffe(0x263, 0x100, buf)` reads `PROPID_WEB_ALLOW_ORIGIN` **at that moment** and the line is `Access-Control-Allow-Origin: ` + value + `\r\n`. There is no cache and no matching against the request's `Origin`: the stored text is sent verbatim, even when it is empty or holds several origins. Plain static files (`FUN_a02c2e54`), daemon HTML status pages, MJPEG headers and the WebSocket handshake do not carry this header; an arbitrary OPTIONS request is not a routed preflight ([HTTP API §2.3](gr2-http-api.md#23-answer-headers)).
- **[found]** The flag is set when the HTTP server starts to `FUN_a00df40e() == 0` ([HTTP API §2.3](gr2-http-api.md#23-answer-headers)), that is 1 unless the camera is in development mode (§5). Network initialisation `FUN_a00e5ba2` stores the 31-byte NUL-terminated `http://www.ricoh-imaging.co.jp` in property `0x263`. Network reset `FUN_a00eb82a` calls that initializer, so a completed `reset network` restores the default origin, not a custom one ([connection §2.1](gr2-connection.md#21-default-name-and-passphrase)). This assumes the reset actually executes; the console can fail before posting its reset message (§2.4). **[inferred]** a retail camera therefore sends `Access-Control-Allow-Origin: http://www.ricoh-imaging.co.jp` until `cors set` changes it.
- **[found]** `cors set <header> <value> <passcode>` (`FUN_a0314754`, exactly 5 shell tokens; other arities do not consume a code):
  1. The stored passcode (`PROPID_SECURITY_CODE`, `0x262`) is read at `0xa031477a` and **immediately replaced by −1** at `0xa0314786`, whatever follows, so a code from `genpasscode` is good for one attempt.
  2. `<header>` must equal `Access-Control-Allow-Origin` (case-insensitive) and `strtol(<passcode>, 0, 10)` must equal the value read in step 1. The stored value is −1 at power-on (table default at `0xa0123d8c`), after `clrpasscode` (store at `0xa031499c`) and after any earlier five-token `cors set`, successful or not. Thus the passcode `-1` is accepted whenever no fresh code is pending: any client can set a valid origin with two requests, one to consume any pending code and the second using `-1`.
  3. `<value>` is `*`, or a text shorter than 256 characters made of up to 24 space-separated origins (several only inside quotes), each: starts with `http://` or `https://` (case-insensitive); host 3 to 63 characters of `A-Z a-z 0-9 - . _`, not starting with `-`; optionally `:` and 1 to 5 digits; the origin does not end with `-`; no path. An empty value (`""`) is accepted and stores the empty string.
  4. Accepted: `FUN_a00e100e(0x263, strlen + 1, value)` stores the value as written; result 0. Anything else: usage, −1, property unchanged.
- **[found]** On the retail/property-backed branch it takes effect at once: the property is read each time these headers are written. A development server keeps sending `*` regardless of the stored value. **[inferred]** from the order of the code (the handler runs before `FUN_a02bccee` queues the answer): the retail answer to `cors set` itself already carries the new origin. A concrete different origin, an empty value or a multiple-origin value can make the browser hide that answer from GR Remote, which then reports `ERROR` and sends `cors genpasscode` (also unreadable). Firmware acceptance of an origin list does not make it valid browser CORS. `*` does not cause this lockout for GR Remote's ordinary cross-origin requests, which do not opt into credentials (`gr/js/grist.js:567–590`).
- **[found]** `PROPID_WEB_ALLOW_ORIGIN` has flag word `0x20000001` in the property flags table (`0xa0124694`), the same class as other saved settings; **[inferred]** it survives power-off.
- GR Remote sends the value unquoted (`gr-remote.js:2323`): `cmd=cors set Access-Control-Allow-Origin http://example.com 1234`. An empty origin field would give two spaces and only 4 tokens → −1 (the page disables the button in that case).

---

## 5. `POST /_gr/shell` **[found]**

Route record `0xa033c2e4`, stub `FUN_a02bc948` (parser only, no exactly-one rule), parameter table `0xa038a374`, group 18, `FUN_a02b5104`.

- `FUN_a00df40e()` must be non-zero: `PROPID_DEST_SETTING` (`0x243`) == `0xff` or `PROPID_DEVEL_MODE` (`0x22d`) ≠ 0. The table defaults are 1 and 0, so on a retail camera **[inferred]** it is 0 and every request answers the fixed `{"errCode": 400,"errMsg": "Bad Request"}` + `\n` (status 200), last error 6000, without running anything.
- In development mode: parameters `cmd` (text as is, `FUN_a02bc23a`), `pset` (`pset %s`, `FUN_a02bc268`), `pget` (`pget %s`, `FUN_a02bc258`), `mpset` (`mpset %s`, `FUN_a02bc248`) each write the one request string; if several are present the last in that order wins. `FUN_a02c0af0` executes the shell **without a whitelist**, then builds `errCode`, `errMsg`, `retCode`, `retStr` and supplemental fields.
- Envelope tokenization independently splits on spaces with `strtok` and keeps at most 33 tokens. The execution lexer has the same token-count cap, but different quoting, escape and line-ending rules (§2.2). After execution, `pget` requires exactly two tokens and a named property (not a numeric ID); it adds the property's enum name when found, otherwise its integer value, and `id`. Unlike public `/_gr`, an unnamed enum value is not serialized as `""`. `pset` requires exactly three tokens and adds `id`, without the corresponding name-only restriction. Invalid arity/name gives fixed 400 and last error 6000 **after any shell side effects**. Quoted command names can execute without matching the envelope's command word. Strings remain unescaped (`FUN_a02c0af0`).
- Shell `pget` (`FUN_a00e1780`) returns the evaluated numeric property value as `retCode`, and its enum name or decimal text as `retStr`; nonzero/negative values are not web failures. The shell permits an optional index even though the ordinary `pget` envelope rejects that arity. Its numeric-ID scan also accepts an empty quoted token as property 0; the same applies to shell `pset` (`FUN_a00e12a2`, `FUN_a002a430`).
- Shell `mpset` (`FUN_a02c0c7c`) validates pair count, rebuilds and executes every `pset`, discards individual results and returns zero. A failed pair does not suppress later pairs. The envelope's `id` joins names from complete pairs. This differs from public `/_gr` validation aborts (§1.9).

---

## 6. What GR Remote gets (summary)

| GR Remote sends | answer | state change |
|---|---|---|
| `mpget=LENS_LOCK AF_LEVER` | §1.6, two integers | none |
| `mpget=BATTERY_LEVEL REMAINING_MEDIA_SIZE_H REMAINING_MEDIA_SIZE_L TOTAL_MEDIA_SIZE_H TOTAL_MEDIA_SIZE_L` | §1.6: a quoted `BATTERY_LEVEL_EMPTY\|LOW\|HALF\|FULL` and four `%d` | none |
| `pset=LENS_LOCK 0\|1`, `pset=SELF_NUM_PICS 1`, `pset=SELF_INTVL 5` | §1.8, `retCode` 0 | integer property set |
| `pset=<P> <ENUM_NAME>` for `SELFTIMER`, `CONT_MODE`, `WB`, `FLASH`, `FOCUS`, `EXP_METERING`, `AUTO_BKT`, `PICT_SIZE`, `PICT_ASPECT`, `CROP_SHOOTING`, `EFFECT`, `IMAGE_SETTINGS`, `DYN_RANGE_COMP` | §1.8, `retCode` 0 (every name GR Remote uses exists, Appendix B) | property := the name's value |
| `pset=PICT_QUALITY …` | fixed 400 | none |
| `mpset=…` | §1.9; 400 at the first `PICT_QUALITY` or bad pair, earlier pairs kept | |
| `cmd=b…` | §2.3, `retCode` 0 | key messages |
| `cmd=mode refresh` | the mode-change wait's result, or −1 immediately in shooting mode with `LENS_LOCK` ≠ 0 (§2.2) | no mode-change message on that lock rejection |
| `cmd=acclock on\|off`, `uilock on\|off`, `lcd sleep on\|off`, `audio resplay 0 1 3`, `led on 1`, `led off 1` | `retCode` 0 | flags of §2.4 |
| `cmd=audio mute on\|off` | `retCode` 0 when the audio driver is ready; otherwise −1 and the mute flag is unchanged (§2.4) | mute flag of §2.4 |
| `cmd=intvlshot start`, `cmd=intvlcomp start` | 0 on the successful path; propagates a failed mode change, including −1 in shooting mode with `LENS_LOCK` ≠ 0 | no start message on mode-change failure (§2.4) |
| `cmd=intvlshot stop`, `cmd=intvlcomp stop` | `retCode` 0 | §2.4 |
| `cmd=slideshow start\|stop` | mode-change result (not unconditionally 0) | message posted only if mode change returns 0 (§2.4) |
| `cmd=sleep`, `shutdown`, `restart`, `restart 900` | `retCode` 0, answered before the camera goes down **[inferred]** | sleep / power off / power off and back on |
| `cmd=reset camera\|shooting\|network\|custom` | first mode-change failure, otherwise the last mode-change result | reset message only after the initial mode-change check passes or is bypassed (§2.4) |
| `cmd=cors genpasscode\|clrpasscode\|get …\|set …` | §2.4, §4 | passcode, origin |

**[found]** Per request, GR Remote tests only `errMsg == "OK"`, and `retCode == 0` for `cors set` (`work/gr-remote/gr/js/gr-app.js:55,143`, `js/gr-remote.js:2323`). This is not an aggregate success test for Transmit. For an array, `postCommands` shares one `callerDfd` among the requests: its first settlement wins. A separate queue deferred is always resolved, even after errors, so later commands still run (`gr/js/gr-app.js:82–161`).

**[found]** Transmit queues non-`pset` selections such as ISO before the combined `mpset`, then `mode refresh` (`work/gr-remote/index.html:342–355,429–435`, `js/gr-remote.js:1473–1499`). Consequently:

- Format only, with the first `mpset` answering Bad Request: the returned promise rejects; refresh is still sent.
- ISO plus Format, with the initial ISO PUT answering OK and the later `mpset` answering Bad Request: the returned promise remains resolved from the PUT; refresh is still sent. The failed property write did not succeed, and this promise result does not establish a visible notification.

## 7. Open questions (hardware)

1. Does a retail camera load `A:/command.txt` (boot flags read by `FUN_a0040d56` / `FUN_a0040d5e`)? If not, every `cmd=` would answer `retCode` −1.
2. Acknowledgement results and blocking time for `FUN_a00c7c2c` on hardware (`mode refresh`, `reset …`, `slideshow …`, `intvlshot start`, `intvlcomp start`). The immediate −1 for a shooting-mode request with `LENS_LOCK` ≠ 0 is statically established (§2.2), including refresh and both interval starts; hardware confirmation of that branch is optional, not an unresolved success condition.
3. Which `Access-Control-Allow-Origin` a factory camera sends (`http://www.ricoh-imaging.co.jp` expected), confirmation that the answer to `cors set` itself already carries the new value, and whether the setting survives power-off. A completed network reset restoring the default origin is **[found]** (§4), not an unresolved persistence question.
4. Optional visual/refresh confirmation of the Wi-Fi Information passcode display. Its formatter is **[found]**: signed-16-bit nonnegative values use `%04d`, negative values yield empty text (§2.4). Acceptance of `cors set … -1` with no fresh code pending is also statically established (§4); a hardware check would only confirm it.
5. Optional confirmation only: the body is settled statically as copied without percent or `+` decoding ([HTTP API §3.3](gr2-http-api.md#33-parameters)), so `cmd=mode%20refresh` and `cmd=mode+refresh` do not split into two tokens; a hardware check would just confirm it.
6. What the key messages do: whether `bdial` overrides the physical dial until it is turned, whether `uilock on` also blocks injected keys, what `bnull` triggers, which LED is type 1, what `bjogleft 2` means.
7. `AF_LEVER`, `LENS_LOCK`, `REMAINING_MEDIA_SIZE_H/L`, `TOTAL_MEDIA_SIZE_H/L` as actually reported (lever position at boot; unit confirmed as bytes; values with no card: the table default is −1).
8. What the camera does with a property written out of its valid set through `pset` (`FUN_a00e0c94` checks nothing): kept, clamped at the next mode refresh, or shown wrongly.
9. Whether an earlier firmware exposed `PICT_QUALITY`. Firmware 3.00's fixed JSON 400 for that pair and GR Remote's first-request promise settlement are **[found]** (§1.9, §6); confirmation on a real camera is optional, not an unresolved question about whether Transmit always fails.
10. Whether `sleep`, `shutdown` and `restart` answer before the network goes down, and whether Wi-Fi comes back after `restart n`.
11. Audio-driver readiness and actual sound output on a running camera. `audio mute` rejects a zero ready flag (`0xa0120ea0 + 8`), but `audio resplay` ignores playback-helper failure and can return 0 without sound (§2.4); that return value alone cannot confirm readiness.
12. What a property name of 64 bytes or more in `mpget`/`mrpget`/`mpset`, or a `cmd` whose first two words exceed 62 bytes, does to a running camera (§1.3, §2.1): the static reading shows unbounded copies.

## Appendix A. Property name tables (all **[found]**, generated from the image)

Columns in A.1–A.4: name as listed by `GET /_gr/p` (lower case; matching is case-insensitive), property id (the shell's `pset` resolves all 198 names to the same ids through `PROPID_<NAME>` or `<NAME>`), enum group (A.1/A.3: byte at `0xa01116a0 + id`, Appendix B), min/max (A.4), and default from the definition table `0xa0122a7c` (first word of each 8-byte record; `-1` = `0xffffffff`). A.2 labels that last column “default / key code”: key properties use their source key code. Only A.5's `@` table has a firmware-name column. The default is the cold-boot table value, not necessarily what a camera with saved settings reports.

### A.1 Enumerated, read-only (`0xa033c770`, 10 entries): `pget` prints a quoted name, `pset` answers 400

| name | id | enum group | default |
|---|---|---|---|
| `battery_level` | `0x24a` | 43 | 3 |
| `battery_type` | `0x24b` | 44 | 0 |
| `ext_flash_mode` | `0x2a6` | 18 | 0 |
| `lens_status` | `0x2cc` | 82 | 0 |
| `media` | `0x2d3` | 42 | 0 |
| `nr_eval` | `0x2af` | 27 | 0 |
| `orientation` | `0x24e` | 52 | 1 |
| `result` | `0x249` | 112 | 0 |
| `sys_error` | `0x248` | 111 | 0 |
| `zoom_running_status` | `0x2cd` | 74 | 0 |

### A.2 Integer, read-only (`0xa033c7c8`, 70 entries): `pget` prints `%d`, `pset` answers 400 (except `lens_lock`, also in A.4)

| name | id | default / key code |
|---|---|---|
| `3a_status` | `0x2a7` | 0 |
| `ael_status` | `0x2b3` | 0 |
| `afc_status` | `0x2b5` | 0 |
| `ext_strobe_status` | `0x251` | 0 |
| `nd_filter_eval` | `0x2b1` | 0 |
| `p_shift` | `0x2b6` | 0 |
| `popup_status` | `0x250` | 0 |
| `afl_status` | `0x2b4` | -2 |
| `dof_pv_status` | `0x2cf` | 0 |
| `intvl_sh_remaining` | `0x2c2` | 0 |
| `lens_lock` | `0x257` | 0 |
| `level_ind_offset` | `0x24f` | 0 |
| `level_ind_pitch` | `0x24d` | 0 |
| `level_ind_roll` | `0x24c` | 0 |
| `macro_eval` | `0x2b0` | 0 |
| `media_detect` | `0x2d7` | 0 |
| `media_protect` | `0x2d6` | 0 |
| `remaining_frame` | `0x2d9` | -1 |
| `remaining_media_size_h` | `0x2de` | -1 |
| `remaining_media_size_l` | `0x2df` | -1 |
| `total_media_size_h` | `0x2dc` | -1 |
| `total_media_size_l` | `0x2dd` | -1 |
| `wifi_status` | `0x260` | 0 |
| `focal_len` | `0x2c8` | 28 |
| `mf_depth_back_dist` | `0x2cb` | 0 |
| `mf_depth_fore_dist` | `0x2ca` | 0 |
| `min_sh_dist` | `0x2c9` | 0 |
| `movie_len` | `0x2da` | 0 |
| `remaining_movie_len` | `0x2db` | -1 |
| `ae_result` | `0x2a8` | 0 |
| `ae_warning` | `0x2aa` | 0 |
| `af_result` | `0x2a9` | 0 |
| `rl` | `0x355` | key `0x2101` |
| `dial` | `0x356` | key `0x2102` |
| `key_wide` | `0x357` | key `0x2103` |
| `key_tele` | `0x358` | key `0x2104` |
| `key_rec` | `0x359` | key `0x2105` |
| `key_up` | `0x35a` | key `0x2106` |
| `key_down` | `0x35b` | key `0x2107` |
| `key_left` | `0x35c` | key `0x2108` |
| `key_right` | `0x35d` | key `0x2109` |
| `key_ok` | `0x35e` | key `0x210a` |
| `key_null` | `0x35f` | key `0x210b` |
| `key_play` | `0x360` | key `0x210c` |
| `key_func` | `0x361` | key `0x210d` |
| `key_trash` | `0x362` | key `0x210e` |
| `key_disp` | `0x363` | key `0x210f` |
| `key_macro` | `0x364` | key `0x2110` |
| `key_direct` | `0x365` | key `0x2111` |
| `key_evf` | `0x366` | key `0x2112` |
| `key_flash` | `0x367` | key `0x2113` |
| `key_power` | `0x368` | key `0x2114` |
| `adj_left` | `0x369` | key `0x2115` |
| `adj_right` | `0x36a` | key `0x2116` |
| `adj_ok` | `0x36b` | key `0x2117` |
| `jog_left` | `0x36c` | key `0x2118` |
| `jog_right` | `0x36d` | key `0x2119` |
| `key_af` | `0x36e` | key `0x211f` |
| `af_lever` | `0x36f` | key `0x2120` |
| `key_effect` | `0x370` | key `0x2121` |
| `crl` | `0x371` | key `0x211a` |
| `sw_popup` | `0x372` | key `0x2201` |
| `detect_usb` | `0x373` | key `0x2202` |
| `detect_video` | `0x374` | key `0x2203` |
| `detect_hdmi` | `0x375` | key `0x2204` |
| `detect_battery` | `0x376` | key `0x2205` |
| `power_on_date` | `0x259` | 0 |
| `power_off_date` | `0x25a` | 0 |
| `pb_pict_count` | `0x2ee` | 0 |
| `pb_pict_cur_index` | `0x2ef` | 0 |

### A.3 Enumerated, writable (`0xa033cd30`, 68 entries): `pget` prints a quoted name; `pset` takes a name or a number, but literal `0` answers 400

The web check rejects any value with no byte above `'0'`, including `0`, `00`, `-0` and `+0` (`FUN_a02bff1e`, §1.7). A zero-valued enum name works, but is not required: `0x0` and `0b0` pass that check and the shell stores zero (`FUN_a00e12a2` → `FUN_a002a430`, §1.8).

| name | id | enum group | default |
|---|---|---|---|
| `adj_btn_1` | `0x19f` | 65 | 1 `ADJ_FUNC_ISO` |
| `adj_btn_2` | `0x1a0` | 65 | 2 `ADJ_FUNC_SIZE` |
| `adj_btn_3` | `0x1a1` | 65 | 3 `ADJ_FUNC_ASPECT` |
| `adj_btn_4` | `0x1a2` | 65 | 4 `ADJ_FUNC_FOCUS` |
| `adj_btn_5` | `0x1a3` | 65 | 6 `ADJ_FUNC_AEMODE` |
| `ael_afl` | `0x1ca` | 96 | 2 `AEL_AFL_TYPE_AF` |
| `aeaf_target_mode` | `0x12d` | 21 | 0 `AEAF_TARGET_MODE_OFF` |
| `aeaf_target_setting` | `0x12e` | 21 | 2 `AEAF_TARGET_MODE_AF` |
| `afc_cont` | `0x1cb` | 95 | 0 `AFC_OFF` |
| `af_drive_mode` | `0x21f` | 105 | 0 `AF_DRIVE_MODE_NORMAL` |
| `pict_aspect` | `0x1d` | 59 | 2 `ASPECT_3_2` |
| `effect` | `0x2b` | 33 | 0 `COLOR_MODE_STANDARD` |
| `image_settings` | `0x2c` | 33 | 0 `COLOR_MODE_STANDARD` |
| `color_space` | `0x208` | 32 | 0 `COLOR_SPACE_SRGB` |
| `usb_conn_type` | `0x1e2` | 2 | 2 `CONNECT_MODE_MSC` |
| `auto_bkt` | `0xf8` | 12 | 0 `CONT_MODE_SINGLE` |
| `cont_mode` | `0xf7` | 12 | 0 `CONT_MODE_SINGLE` |
| `conversion_lens` | `0x21c` | 39 | 0 `CONVERSION_LENS_OFF` |
| `shift_crop_region` | `0x14b` | 103 | 1 `CROP_REGION_LEFT` |
| `crop_shooting` | `0x21` | 102 | 0 `CROP_SIZE_ORIGINAL` |
| `date_time_format` | `0x1e3` | 49 | 0 `DATE_FORMAT_YMD` |
| `date_imprint` | `0xfc` | 48 | 0 `DATE_STAMP_OFF` |
| `img_dir_suffix` | `0x1df` | 101 | 0 `DIR_SUFFIX_NORMAL` |
| `dyn_range_comp` | `0x130` | 28 | 0 `DYNAMIC_RANGE_OFF` |
| `efx_btn_cont` | `0x1a7` | 68 | 0 `EFX_BTN_CONT_FUNC_WIFI` |
| `flash` | `0x19` | 17 | 2 `FLASH_MODE_AUTO` |
| `flash_synchro` | `0xf5` | 19 | 0 `FLASH_SYNCHRO_FRONT` |
| `flash_wireless_ch` | `0xf6` | 20 | 0 `FLASH_WIRELESS_CH_1` |
| `flicker_reduction_mode` | `0x14c` | 88 | 0 `FLICKER_REDUCTION_OFF` |
| `fn_btn_1` | `0x1a4` | 67 | 11 `FN_BTN_FUNC_FA_AEAF` |
| `fn_btn_2_trash` | `0x1a5` | 67 | 25 `FN_BTN_FUNC_SELFTIMER` |
| `fn_btn_3_efx` | `0x1a6` | 67 | 10 `FN_BTN_FUNC_EFFECT` |
| `focus_assist_mag_type` | `0x14f` | 90 | 0 `FOCUS_ASSIST_MAG_TYPE_PARTIAL` |
| `focus_assist_mode` | `0x14d` | 89 | 0 `FOCUS_ASSIST_OFF` |
| `afl_focus_mode` | `0x1cd` | 16 | 0 `FOCUS_MODE_UNDEFINED` |
| `focus` | `0x26` | 16 | 2 `FOCUS_MODE_MULTI` |
| `focus_last_af` | `0x27` | 16 | 2 `FOCUS_MODE_MULTI` |
| `focus_tracking_last_af` | `0x28` | 16 | 2 `FOCUS_MODE_MULTI` |
| `frame_rate` | `0x23` | 24 | 2 `FRAME_RATE_30` |
| `full_press_snap` | `0x154` | 30 | 1 `FULL_PRESS_SNAP_ON` |
| `grid_guide_disp` | `0x1da` | 58 | 1 `GRID_GUIDE_DISP_3X3DIV` |
| `hdmi_output` | `0x1e6` | 47 | 0 `HDMI_OUTPUT_AUTO` |
| `intvl_composite_save_mode` | `0x135` | 79 | 0 `INTVL_COMP_SAVE_OFF` |
| `iso_step` | `0x20e` | 71 | 0 `ISO_STEP_1EV` |
| `language` | `0x1e4` | 50 | 0 `LANGUAGE_JAPANESE` |
| `lcd_brightness_mode` | `0x20f` | 72 | 0 `LCD_BRIGHTNESS_MODE_AUTO` |
| `level_disp` | `0x1d9` | 57 | 2 `LEVEL_DISP_LEVEL_TILT` |
| `manual_wb_area` | `0x20a` | 69 | 1 `MANUAL_WB_AREA_SPOT` |
| `exp_metering` | `0x2a` | 14 | 0 `METERING_MODE_MULTI` |
| `miniture_landscape` | `0x148` | 87 | 0 `MINITURE_HORIZON` |
| `m_mode_dial_setting` | `0x1c8` | 76 | 0 `M_MODE_DIAL_SETTING_VAR1` |
| `m_mode_one_press` | `0x1c6` | 75 | 0 `M_MODE_ONE_PRESS_AV` |
| `movie_size` | `0x22` | 23 | 70780800 `MOVIE_SIZE_FULL_HD` |
| `noise_reduction` | `0xef` | 27 | 4 `NOISE_REDUCTION_AUTO` |
| `pb_mode_dial_setting` | `0x1c9` | 77 | 0 `PB_MODE_DIAL_SETTING_VAR1` |
| `pict_size` | `0x1e` | 93 | 2 `PICT_SIZE_L` |
| `playback_order` | `0x20b` | 70 | 1 `PLAYBACK_ORDER_SH_DATETIME` |
| `program_line` | `0x155` | 104 | 0 `PROGRAM_LINE_NORMAL` |
| `selftimer` | `0x1a` | 13 | 0 `SELF_MODE_OFF` |
| `sh_disp_mode` | `0x114` | 55 | 0 `SHOOTING_DISP_MODE_1` |
| `snap_focal_len` | `0x29` | 80 | 4 `SNAP_FOCAL_LEN_2_5M` |
| `super_reso` | `0xee` | 26 | 0 `SUPER_RESO_OFF` |
| `switch_shooting_mode` | `0x382` | 5 | 0 `SHOOTING_MODE_UNDEFINED` |
| `tav_auto_shift` | `0x152` | 94 | 0 `TAV_AUTO_SHIFT_OFF` |
| `video_out_mode` | `0x1e5` | 46 | 0 `VIDEO_OUT_MODE_NTSC` |
| `wb` | `0xfe` | 31 | 1 `WB_MODE_I_AUTO` |
| `wifi_auth_mode` | `0x204` | 108 | 2 `WIFI_AUTH_MODE_WPA2` |
| `nd_filter` | `0x147` | 86 | 1 `ND_FILTER_AUTO` |

### A.4 Integer, writable with range (`0xa033ca00`, 50 entries): `pget` prints `%d`; `pset` value must satisfy min ≤ `strtol(value, 0, 10)` ≤ max

| name | id | min | max | default |
|---|---|---|---|---|
| `fn_btn_disp` | `0x1a8` | 0 | 1 | 1 |
| `ael_afl_lock_hold` | `0x1cc` | 0 | 1 | 0 |
| `aess_auto_shift` | `0x132` | 0 | 1 | 0 |
| `af_aux_light` | `0x1d0` | 0 | 1 | 1 |
| `card_sequence_num` | `0x1e1` | 0 | 1 | 1 |
| `direct_iso_control` | `0x1c7` | 0 | 1 | 0 |
| `electronic_shutter` | `0x151` | 0 | 1 | 0 |
| `floating_black_level` | `0x136` | 0 | 1 | 1 |
| `focus_sound` | `0x1d3` | 0 | 1 | 1 |
| `information_disp` | `0x20d` | 0 | 1 | 0 |
| `lcd_auto_dim` | `0x1d8` | 0 | 1 | 1 |
| `lcd_brightness` | `0x1cf` | 0 | 8 | 4 |
| `level_sound` | `0x1d1` | 0 | 1 | 0 |
| `long_time_nr` | `0x153` | 0 | 1 | 1 |
| `macro` | `0x18` | 0 | 1 | 0 |
| `manual_focus_dist` | `0x2c5` | -1 | 2147483647 | -1 |
| `miniture_center` | `0x149` | 0 | 100 | 50 |
| `miniture_width` | `0x14a` | 5 | 100 | 50 |
| `multi_expo_auto_expo` | `0x143` | 0 | 1 | 1 |
| `multi_expo_composite_save` | `0x145` | 0 | 1 | 0 |
| `multi_expo_original_save` | `0x144` | 0 | 1 | 0 |
| `pb_animation` | `0x1dd` | 0 | 1 | 1 |
| `pb_auto_rotate` | `0x1db` | 0 | 1 | 1 |
| `power_btn_lamp` | `0x21e` | 0 | 1 | 1 |
| `record_pos` | `0x207` | 0 | 1 | 0 |
| `safty_auto_shift` | `0x131` | 0 | 1 | 0 |
| `self_intvl` | `0xfa` | 1 | 10 | 5 |
| `self_num_pics` | `0xf9` | 1 | 10 | 2 |
| `selftimer_sound` | `0x1d4` | 0 | 1 | 1 |
| `shut_sound` | `0x1d2` | 0 | 1 | 1 |
| `shutter_confirmation` | `0x1ce` | 0 | 1 | 0 |
| `store_menu_cur_pos` | `0x209` | 0 | 1 | 1 |
| `target_zoom_play` | `0x21d` | 0 | 1 | 1 |
| `time_synchronization` | `0x206` | 0 | 1 | 0 |
| `vignetting_correction` | `0x220` | 0 | 1 | 1 |
| `wb_custom` | `0x10f` | 2500 | 10000 | 5000 |
| `white_satu_disp` | `0x1dc` | 0 | 1 | 0 |
| `ope_sound_vol` | `0x1d5` | 0 | 3 | 2 |
| `manual_wb_bgain` | `0x2bc` | -2147483648 | 2147483647 | 0 |
| `manual_wb_rgain` | `0x2bb` | -2147483648 | 2147483647 | 0 |
| `intvl_composite_sec` | `0x134` | 0 | 2147483647 | 1 |
| `intvl_sh_sec` | `0xfb` | 1 | 2147483647 | 1 |
| `intvl_sh_num_pics` | `0x146` | -1 | 2147483647 | -1 |
| `lcd_conf_time` | `0x1d6` | -1 | 2147483647 | 500 |
| `auto_power_off` | `0x1d7` | 0 | 2147483647 | 300 |
| `time_to_retract` | `0x230` | 0 | 2147483647 | 60 |
| `sleep_time` | `0x1e7` | 0 | 2147483647 | 0 |
| `auto_power_on` | `0x22f` | 0 | 2147483647 | 0 |
| `user_const` | `0x22e` | -2147483648 | 2147483647 | 0 |
| `lens_lock` | `0x257` | 0 | 1 | 0 |

### A.5 Names accepted but not listed by `/_gr/p`

`@` names (`0xa033d0a8`, 18 entries; matched only when the token starts with `@`; `pget` prints a quoted text made by the formatter, `pset` converts the text with the parser and runs `pset <id> <number>`). Unrecognised text returns `0x00a98ac7` (11111111) from `0xa03133e0`; `FUN_a02c04a6` passes it on unchecked for both `pset` (`0xa02c0720`) and `mpset` (`0xa02c0912`), so it is stored like any other number (§1.8), not rejected. All six parser stubs (`0xa031345a`, `0xa0313462`, `0xa031346a`, `0xa0313472`, `0xa031347a`, `0xa0313482`) consist of four instructions: load a fixed-name table into r3, a value-formatter Thumb pointer into r2 and a list-getter Thumb pointer into r1, then branch to `0xa03133e0`. That routine tries the fixed names and then the formatted values from the list. The stubs and shared parser were read in the disassembly, rather than relying on Ghidra function boundaries.

| name | id | firmware name | formatter (get) | parser (set) |
|---|---|---|---|---|
| `@av` | `0x17` | `PROPID_AV` | `FUN_a03134be` | `FUN_a031345a` |
| `@tv` | `0x16` | `PROPID_TV` | `FUN_a031348a` | `FUN_a0313462` |
| `@sv` | `0x110` | `PROPID_SV` | `FUN_a03134f2` | `FUN_a031346a` |
| `@exp_comp` | `0xfd` | `PROPID_EXP_COMP` | `FUN_a0313526` | `FUN_a0313472` |
| `@flash_exp_delta` | `0xf3` | `PROPID_FLASH_EXP_DELTA` | `FUN_a0313526` | `FUN_a0313472` |
| `@flash_man_delta` | `0xf4` | `PROPID_FLASH_MAN_DELTA` | `FUN_a031355a` | `FUN_a0313482` |
| `@iso_auto_hi_max` | `0x111` | `PROPID_ISO_AUTO_SV_MAX` | `FUN_a03134f2` | `FUN_a031346a` |
| `@iso_auto_hi_min` | `0x112` | `PROPID_ISO_AUTO_SV_MIN` | `FUN_a03134f2` | `FUN_a031346a` |
| `@iso_auto_hi_tv` | `0x113` | `PROPID_ISO_AUTO_CHANGE_TV` | `FUN_a031348a` | `FUN_a0313462` |
| `@nr_iso:weak` | `0xf0` | `PROPID_NR_ISO` | `FUN_a03134f2` | `FUN_a031346a` |
| `@nr_iso:medium` | `0xf1` | `PROPID_NR_ISO_1` | `FUN_a03134f2` | `FUN_a031346a` |
| `@nr_iso:strong` | `0xf2` | `PROPID_NR_ISO_2` | `FUN_a03134f2` | `FUN_a031346a` |
| `@ae_bkt_1_2_val:1` | `0x137` | `PROPID_AE_BKT_1_2_VAL` | `FUN_a0313526` | `FUN_a031347a` |
| `@ae_bkt_1_2_val:2` | `0x138` | `PROPID_AE_BKT_1_2_VAL_1` | `FUN_a0313526` | `FUN_a031347a` |
| `@ae_bkt_1_2_val:3` | `0x139` | `PROPID_AE_BKT_1_2_VAL_2` | `FUN_a0313526` | `FUN_a031347a` |
| `@ae_bkt_1_3_val:1` | `0x13a` | `PROPID_AE_BKT_1_3_VAL` | `FUN_a0313526` | `FUN_a0313472` |
| `@ae_bkt_1_3_val:2` | `0x13b` | `PROPID_AE_BKT_1_3_VAL_1` | `FUN_a0313526` | `FUN_a0313472` |
| `@ae_bkt_1_3_val:3` | `0x13c` | `PROPID_AE_BKT_1_3_VAL_2` | `FUN_a0313526` | `FUN_a0313472` |

Indexed enumerated names (`0xa033d048`, 5 entries; written `name:INDEXNAME`; `pget` prints a quoted enum name; record = name, base id, index list, invalid index):

| name | base id | value enum group | index list (WebStrings list no.) |
|---|---|---|---|
| `color_mode_vignetting` | `0x76` | 36 | 10 |
| `color_mode_hue` | `0x8e` | 34 | 10 |
| `color_mode_toning_effect` | `0xa6` | 37 | 10 |
| `efx_bkt_val` | `0x13d` | 33 | 11 |
| `wb_bkt_preset_val` | `0x13f` | 31 | 11 |

Indexed integer names (`0xa033cf58`, 9 entries; written `name:INDEXNAME`; `pget` prints `%d`; `pset` range-checks with the range of the first row that has the same base id, so `wb_comp` is checked against −8…8, §1.7):

| name | base id | min | max | index list |
|---|---|---|---|---|
| `wb_comp_ba` | `0xff` | -8 | 8 | 9 |
| `wb_comp_mg` | `0xff` | -8 | 8 | 9 |
| `wb_comp` | `0xff` | -2147483648 | 2147483647 | 9 |
| `color_mode_saturation` | `0x2e` | 1 | 9 | 10 |
| `color_mode_contrast` | `0x46` | -2 | 2147483647 | 10 |
| `color_mode_sharpness` | `0x5e` | 1 | 9 | 10 |
| `color_mode_clarity` | `0xbe` | 1 | 9 | 10 |
| `color_mode_glossiness` | `0xd6` | 1 | 9 | 10 |
| `contrast_bkt_val` | `0x141` | 1 | 9 | 11 |

Index list 9 (`0xa0341658`): `WB_MODE_AUTO` 0, `WB_MODE_I_AUTO` 1, `WB_MODE_DAYLIGHT` 2, `WB_MODE_SHADE` 3, `WB_MODE_CLOUDY` 4, `WB_MODE_INCANDESCENT1` 5, `WB_MODE_INCANDESCENT2` 6, `WB_MODE_FLUORESCENT1` 7, `WB_MODE_FLUORESCENT2` 8, `WB_MODE_FLUORESCENT3` 9, `WB_MODE_FLUORESCENT4` 10, `WB_MODE_MANUAL` 11, `WB_MODE_CTE` 12, `WB_MODE_CUSTOM` 13. Index list 10 (`0xa0341780`): the `COLOR_MODE_…` names 0 to 20 of group 33 (`COLOR_MODE_STANDARD` … `COLOR_MODE_PORTRAIT`, without `EFFECT_TOP`/`EFFECT_END`).

Index list 11 (`0xa0341958`): `2` → 0, `3` → 1, **empty name → 0**. Its third entry is `{ "", 0 }`; `FUN_a03136a2` stops only when an entry's value equals the list's end value 2, so it compares this empty name. Thus `efx_bkt_val:`, `wb_bkt_preset_val:` and `contrast_bkt_val:` address element 0, just like `…:2`, for reads and writes. Lists 9/10 instead end on empty-name entries with their end values 16/25, so `wb_comp:` and `color_mode_hue:` are refused. Indexed `pget`/`mpget` read with `FUN_a00e1158(base id, index)` (evaluated), whereas `rpget`/`mrpget` use `FUN_a00e1150(base id, index)` (raw). Both pass their getter to `0xa00e10b0`, which reads element `index` from the slots starting at `base id` (§1.5–§1.6). GR Remote's predefined requests use none of these indexed or `@` names.

## Appendix B. Enumerated names (table of 113 groups at `0xa05ba6d0`; property → group byte at `0xa01116a0 + id`) **[found]**

`value name` pairs in table order. Value → name (`FUN_a00f2294`) returns the first entry with that value (so 5 in group 33 is `COLOR_MODE_BW`, 21 is `EFFECT_END`); a value with no entry prints `""`. Name → value (`FUN_a00f2392`) searches **all** 113 groups in order, case-insensitively, and no name occurs in two groups. Only the groups used by the names of Appendix A are listed; the `…_COUNT` entries are real, settable names.

- **Group 2** (`usb_conn_type`): 0 `CONNECT_MODE_UNDEFINED`, 1 `CONNECT_MODE_PTP`, 2 `CONNECT_MODE_MSC`, 3 `CONNECT_MODE_WIFI`, 4 `CONNECT_MODE_COUNT`
- **Group 5** (`switch_shooting_mode`): 0 `SHOOTING_MODE_UNDEFINED`, 1 `SHOOTING_MODE_AUTO`, 2 `SHOOTING_MODE_P`, 3 `SHOOTING_MODE_AV`, 4 `SHOOTING_MODE_TV`, 5 `SHOOTING_MODE_TAV`, 6 `SHOOTING_MODE_M`, 7 `SHOOTING_MODE_MOVIE`, 8 `SHOOTING_MODE_COUNT`
- **Group 12** (`auto_bkt`, `cont_mode`): 0 `CONT_MODE_SINGLE`, 1 `CONT_MODE_CONTINUOUS`, 2 `CONT_MODE_STREAM`, 3 `CONT_MODE_MEMORY`, 4 `CONT_MODE_MP_LOW`, 5 `CONT_MODE_MP_HIGH`, 6 `CONT_MODE_HS_LOW`, 7 `CONT_MODE_HS_HIGH`, 8 `CONT_MODE_AF_CONTINUOUS`, 9 `CONT_MODE_BKT_AE`, 10 `CONT_MODE_BKT_AE_03`, 11 `CONT_MODE_BKT_WB`, 12 `CONT_MODE_BKT_WB_PRESET`, 13 `CONT_MODE_BKT_DR`, 14 `CONT_MODE_BKT_CONTRAST`, 15 `CONT_MODE_BKT_EFX`, 16 `CONT_MODE_INTERVAL`, 17 `CONT_MODE_BKT_IMG`, 18 `CONT_MODE_BKT_COLOR`, 19 `CONT_MODE_BKT_ISO`, 20 `CONT_MODE_BKT_FOCUS`, 21 `CONT_MODE_COUNT`
- **Group 13** (`selftimer`): 0 `SELF_MODE_OFF`, 1 `SELF_MODE_10SEC`, 2 `SELF_MODE_2SEC`, 3 `SELF_MODE_CUSTOM`, 4 `SELF_MODE_COUNT`
- **Group 14** (`exp_metering`): 0 `METERING_MODE_MULTI`, 1 `METERING_MODE_CENTER`, 2 `METERING_MODE_SPOT`, 3 `METERING_MODE_COUNT`
- **Group 16** (`afl_focus_mode`, `focus`, `focus_last_af`, `focus_tracking_last_af`): 0 `FOCUS_MODE_UNDEFINED`, 1 `FOCUS_MODE_MANUAL`, 2 `FOCUS_MODE_MULTI`, 3 `FOCUS_MODE_SPOT`, 4 `FOCUS_MODE_SNAP`, 5 `FOCUS_MODE_INFINITY`, 6 `FOCUS_MODE_MULTI_TARGET`, 7 `FOCUS_MODE_FACE`, 8 `FOCUS_MODE_TRACKING`, 9 `FOCUS_MODE_PINPOINT`, 10 `FOCUS_MODE_MOVIE_AF`, 11 `FOCUS_MODE_COUNT`
- **Group 17** (`flash`): 0 `FLASH_MODE_OFF`, 1 `FLASH_MODE_AUTO_OFF`, 2 `FLASH_MODE_AUTO`, 3 `FLASH_MODE_ON`, 4 `FLASH_MODE_REDEYE`, 5 `FLASH_MODE_SLOW_SYNC`, 6 `FLASH_MODE_MANUAL`, 7 `FLASH_MODE_REDEYE_ON`, 8 `FLASH_MODE_REDEYE_SLOW_SYNC`, 9 `FLASH_MODE_WIRELESS`, 10 `FLASH_MODE_COUNT`
- **Group 18** (`ext_flash_mode`): 0 `EXT_FLASH_MODE_OFF`, 1 `EXT_FLASH_MODE_TTL`, 2 `EXT_FLASH_MODE_AUTO_2_8`, 3 `EXT_FLASH_MODE_AUTO_4`, 4 `EXT_FLASH_MODE_AUTO_5_6`, 5 `EXT_FLASH_MODE_MANUAL_1_4`, 6 `EXT_FLASH_MODE_MANUAL_FULL`, 7 `EXT_FLASH_MODE_MANUAL`, 8 `EXT_FLASH_MODE_COUNT`
- **Group 19** (`flash_synchro`): 0 `FLASH_SYNCHRO_FRONT`, 1 `FLASH_SYNCHRO_REAR`, 2 `FLASH_SYNCHRO_COUNT`
- **Group 20** (`flash_wireless_ch`): 0 `FLASH_WIRELESS_CH_1`, 1 `FLASH_WIRELESS_CH_2`, 2 `FLASH_WIRELESS_CH_3`, 3 `FLASH_WIRELESS_CH_4`, 4 `FLASH_WIRELESS_CH_COUNT`
- **Group 21** (`aeaf_target_mode`, `aeaf_target_setting`): 0 `AEAF_TARGET_MODE_OFF`, 1 `AEAF_TARGET_MODE_AE`, 2 `AEAF_TARGET_MODE_AF`, 3 `AEAF_TARGET_MODE_AEAF`, 4 `AEAF_TARGET_MODE_COUNT`
- **Group 23** (`movie_size`): 70780800 `MOVIE_SIZE_FULL_HD`, 47187200 `MOVIE_SIZE_HD`, 31457920 `MOVIE_SIZE_VGA`
- **Group 24** (`frame_rate`): 0 `FRAME_RATE_60`, 1 `FRAME_RATE_50`, 2 `FRAME_RATE_30`, 3 `FRAME_RATE_25`, 4 `FRAME_RATE_24`, 5 `FRAME_RATE_15`, 6 `FRAME_RATE_COUNT`
- **Group 26** (`super_reso`): 0 `SUPER_RESO_OFF`, 1 `SUPER_RESO_ON`, 2 `SUPER_RESO_WEAK`, 3 `SUPER_RESO_STRONG`, 4 `SUPER_RESO_AUTO`, 5 `SUPER_RESO_COUNT`
- **Group 27** (`nr_eval`, `noise_reduction`): 0 `NOISE_REDUCTION_OFF`, 1 `NOISE_REDUCTION_WEAK`, 2 `NOISE_REDUCTION_MEDIUM`, 3 `NOISE_REDUCTION_STRONG`, 4 `NOISE_REDUCTION_AUTO`, 5 `NOISE_REDUCTION_MANUAL`, 6 `NOISE_REDUCTION_COUNT`
- **Group 28** (`dyn_range_comp`): 0 `DYNAMIC_RANGE_OFF`, 1 `DYNAMIC_RANGE_ON`, 2 `DYNAMIC_RANGE_VERY_WEAK`, 3 `DYNAMIC_RANGE_WEAK`, 4 `DYNAMIC_RANGE_MEDIUM`, 5 `DYNAMIC_RANGE_STRONG`, 6 `DYNAMIC_RANGE_AUTO`, 7 `DYNAMIC_RANGE_COUNT`
- **Group 30** (`full_press_snap`): 0 `FULL_PRESS_SNAP_OFF`, 1 `FULL_PRESS_SNAP_ON`, 2 `FULL_PRESS_SNAP_ON_ISO_AUTO_HI`, 3 `FULL_PRESS_SNAP_COUNT`
- **Group 31** (`wb`, `wb_bkt_preset_val`): 0 `WB_MODE_AUTO`, 1 `WB_MODE_I_AUTO`, 2 `WB_MODE_DAYLIGHT`, 3 `WB_MODE_SHADE`, 4 `WB_MODE_CLOUDY`, 5 `WB_MODE_INCANDESCENT1`, 6 `WB_MODE_INCANDESCENT2`, 7 `WB_MODE_FLUORESCENT1`, 8 `WB_MODE_FLUORESCENT2`, 9 `WB_MODE_FLUORESCENT3`, 10 `WB_MODE_FLUORESCENT4`, 11 `WB_MODE_MANUAL`, 12 `WB_MODE_CTE`, 13 `WB_MODE_CUSTOM`, 14 `WB_MODE_MANUALEXE`, 15 `WB_MODE_NO_SHOOT`, 16 `WB_MODE_COUNT`
- **Group 32** (`color_space`): 0 `COLOR_SPACE_SRGB`, 1 `COLOR_SPACE_ADOBERGB`, 2 `COLOR_SPACE_COUNT`
- **Group 33** (`effect`, `image_settings`, `efx_bkt_val`): 0 `COLOR_MODE_STANDARD`, 1 `COLOR_MODE_VIVID`, 2 `COLOR_MODE_BRIGHT`, 3 `COLOR_MODE_CUSTOM1`, 4 `COLOR_MODE_CUSTOM2`, 5 `COLOR_MODE_BW`, 5 `EFFECT_TOP`, 6 `COLOR_MODE_BW_TE`, 7 `COLOR_MODE_HIGH_BW`, 8 `COLOR_MODE_CROSS_PROCESS`, 9 `COLOR_MODE_POSI_FILM`, 10 `COLOR_MODE_BLEACH_BYPASS`, 11 `COLOR_MODE_RETRO`, 12 `COLOR_MODE_MINIATURE`, 13 `COLOR_MODE_HIGH_KEY`, 14 `COLOR_MODE_SLIGHT`, 15 `COLOR_MODE_SHIFT_CROP`, 16 `COLOR_MODE_CLARITY`, 17 `COLOR_MODE_SHINY`, 18 `COLOR_MODE_MIYABI`, 19 `COLOR_MODE_HDR_TONE`, 20 `COLOR_MODE_PORTRAIT`, 21 `EFFECT_END`, 21 `COLOR_MODE_RESERVE1`, 22 `COLOR_MODE_RESERVE2`, 23 `COLOR_MODE_RESERVE3`, 24 `COLOR_MODE_NO_SHOOT`, 25 `COLOR_MODE_COUNT`
- **Group 34** (`color_mode_hue`): 0 `HUE_OFF`, 1 `HUE_BASIC`, 2 `HUE_MAGENTA`, 3 `HUE_YELLOW`, 4 `HUE_NORMAL`, 5 `HUE_WARM`, 6 `HUE_COOL`, 7 `HUE_COUNT`
- **Group 36** (`color_mode_vignetting`): 0 `VIGNETTING_OFF`, 1 `VIGNETTING_WEAK`, 2 `VIGNETTING_MEDIUM`, 3 `VIGNETTING_STRONG`, 4 `VIGNETTING_COUNT`
- **Group 37** (`color_mode_toning_effect`): 0 `TONING_EFFECT_OFF`, 1 `TONING_EFFECT_SEPIA`, 2 `TONING_EFFECT_RED`, 3 `TONING_EFFECT_GREEN`, 4 `TONING_EFFECT_BLUE`, 5 `TONING_EFFECT_PURPLE`, 6 `TONING_EFFECT_MONO`, 7 `TONING_EFFECT_COLOR`, 8 `TONING_EFFECT_COUNT`
- **Group 39** (`conversion_lens`): 0 `CONVERSION_LENS_OFF`, 1 `CONVERSION_LENS_TELE`, 2 `CONVERSION_LENS_WIDE`, 3 `CONVERSION_LENS_MACRO`, 4 `CONVERSION_LENS_SELECT`, 5 `CONVERSION_LENS_COUNT`
- **Group 42** (`media`): 0 `MEDIA_UNDEFINED`, 1 `MEDIA_INTERNAL`, 2 `MEDIA_EXTERNAL`, 3 `MEDIA_COUNT`
- **Group 43** (`battery_level`): 0 `BATTERY_LEVEL_EMPTY`, 1 `BATTERY_LEVEL_LOW`, 2 `BATTERY_LEVEL_HALF`, 3 `BATTERY_LEVEL_FULL`, 4 `BATTERY_LEVEL_COUNT`
- **Group 44** (`battery_type`): 0 `BATTERY_TYPE_AC`, 1 `BATTERY_TYPE_LI`, 2 `BATTERY_TYPE_NIMH`, 3 `BATTERY_TYPE_ALKALINE`, 4 `BATTERY_TYPE_NONE`, 5 `BATTERY_TYPE_COUNT`
- **Group 46** (`video_out_mode`): 0 `VIDEO_OUT_MODE_NTSC`, 1 `VIDEO_OUT_MODE_PAL`, 2 `VIDEO_OUT_MODE_COUNT`
- **Group 47** (`hdmi_output`): 0 `HDMI_OUTPUT_AUTO`, 1 `HDMI_OUTPUT_1080I`, 2 `HDMI_OUTPUT_720P`, 3 `HDMI_OUTPUT_480P`, 4 `HDMI_OUTPUT_COUNT`
- **Group 48** (`date_imprint`): 0 `DATE_STAMP_OFF`, 1 `DATE_STAMP_YMD`, 2 `DATE_STAMP_DHM`, 3 `DATE_STAMP_COUNT`
- **Group 49** (`date_time_format`): 0 `DATE_FORMAT_YMD`, 1 `DATE_FORMAT_MDY`, 2 `DATE_FORMAT_DMY`, 3 `DATE_FORMAT_COUNT`
- **Group 50** (`language`): 0 `LANGUAGE_JAPANESE`, 1 `LANGUAGE_ENGLISH`, 2 `LANGUAGE_FRENCH`, 3 `LANGUAGE_GERMAN`, 4 `LANGUAGE_CHINESE_SIMPLIFIED`, 5 `LANGUAGE_CHINESE_TRADITIONAL`, 6 `LANGUAGE_SPANISH`, 7 `LANGUAGE_ITALIAN`, 8 `LANGUAGE_KOREAN`, 9 `LANGUAGE_RUSSIAN`, 10 `LANGUAGE_DUTCH`, 11 `LANGUAGE_SWEDISH`, 12 `LANGUAGE_DANISH`, 13 `LANGUAGE_PORTUGUESE`, 14 `LANGUAGE_FINNISH`, 15 `LANGUAGE_POLISH`, 16 `LANGUAGE_CZECH`, 17 `LANGUAGE_HUNGARIAN`, 18 `LANGUAGE_TURKISH`, 19 `LANGUAGE_GREEK`, 20 `LANGUAGE_THAI`, 21 `LANGUAGE_COUNT`, 21 `LANGUAGE_RESIDENT_MONITORING`, 255 `LANGUAGE_UNDEFINED`
- **Group 52** (`orientation`): 0 `ORIENTATION_UNDEFINED`, 1 `ORIENTATION_DEFAULT`, 2 `ORIENTATION_90`, 3 `ORIENTATION_180`, 4 `ORIENTATION_270`, 5 `ORIENTATION_COUNT`
- **Group 55** (`sh_disp_mode`): 0 `SHOOTING_DISP_MODE_1`, 1 `SHOOTING_DISP_MODE_2`, 2 `SHOOTING_DISP_MODE_3`, 3 `SHOOTING_DISP_MODE_OFF`, 4 `SHOOTING_DISP_MODE_COUNT`
- **Group 57** (`level_disp`): 0 `LEVEL_DISP_OFF`, 1 `LEVEL_DISP_LEVEL`, 2 `LEVEL_DISP_LEVEL_TILT`, 3 `LEVEL_DISP_COUNT`
- **Group 58** (`grid_guide_disp`): 0 `GRID_GUIDE_DISP_OFF`, 1 `GRID_GUIDE_DISP_3X3DIV`, 2 `GRID_GUIDE_DISP_4X4DIV`, 3 `GRID_GUIDE_DISP_CENTER`, 4 `GRID_GUIDE_DISP_COUNT`
- **Group 59** (`pict_aspect`): 0 `ASPECT_16_9`, 1 `ASPECT_4_3`, 2 `ASPECT_3_2`, 3 `ASPECT_1_1`, 4 `ASPECT_COUNT`
- **Group 65** (`adj_btn_1`, `adj_btn_2`, `adj_btn_3`, `adj_btn_4`, `adj_btn_5`): 0 `ADJ_FUNC_NONE`, 1 `ADJ_FUNC_ISO`, 2 `ADJ_FUNC_SIZE`, 3 `ADJ_FUNC_ASPECT`, 4 `ADJ_FUNC_FOCUS`, 5 `ADJ_FUNC_QUALITYADJ`, 6 `ADJ_FUNC_AEMODE`, 7 `ADJ_FUNC_CONTREC`, 8 `ADJ_FUNC_BRACKET`, 9 `ADJ_FUNC_FLASHADJ`, 10 `ADJ_FUNC_MANUFLASH`, 11 `ADJ_FUNC_DRCORRECTION`, 12 `ADJ_FUNC_SNAPFOCUSDIST`, 13 `ADJ_FUNC_EFFECT`, 14 `ADJ_FUNC_FRAMERATE`, 15 `ADJ_FUNC_EV`, 16 `ADJ_FUNC_WB`, 17 `ADJ_FUNC_WBCOMP`, 18 `ADJ_FUNC_TEXT_DENSITY`, 19 `ADJ_FUNC_AEAF`, 20 `ADJ_FUNC_FO_AREA`, 21 `ADJ_FUNC_NDFILTER`, 22 `ADJ_FUNC_COUNT`
- **Group 67** (`fn_btn_1`, `fn_btn_2_trash`, `fn_btn_3_efx`): 0 `FN_BTN_FUNC_NONE`, 1 `FN_BTN_FUNC_CROP_M`, 2 `FN_BTN_FUNC_AFSPOT`, 3 `FN_BTN_FUNC_AFPINPOINT`, 4 `FN_BTN_FUNC_AFMF`, 5 `FN_BTN_FUNC_AFSNAP`, 6 `FN_BTN_FUNC_AFTRACKING`, 7 `FN_BTN_FUNC_JPEGRAW`, 8 `FN_BTN_FUNC_JPEGRAWPLUS`, 9 `FN_BTN_FUNC_NDFILTER`, 10 `FN_BTN_FUNC_EFFECT`, 11 `FN_BTN_FUNC_FA_AEAF`, 12 `FN_BTN_FUNC_ISO`, 13 `FN_BTN_FUNC_SIZE`, 14 `FN_BTN_FUNC_ASPECT`, 15 `FN_BTN_FUNC_FOCUS`, 16 `FN_BTN_FUNC_SNAP_FOCAL_LEN`, 17 `FN_BTN_FUNC_QUALITYADJ`, 18 `FN_BTN_FUNC_AEMODE`, 19 `FN_BTN_FUNC_CONTREC`, 20 `FN_BTN_FUNC_MULTI_EXPOSURE`, 21 `FN_BTN_FUNC_BRACKET`, 22 `FN_BTN_FUNC_FLASHADJ`, 23 `FN_BTN_FUNC_MANUFLASH`, 24 `FN_BTN_FUNC_DRCORRECTION`, 25 `FN_BTN_FUNC_SELFTIMER`, 26 `FN_BTN_FUNC_FRAMERATE`, 27 `FN_BTN_FUNC_MINI_SETTING`, 28 `FN_BTN_FUNC_CROP_M_S`, 29 `FN_BTN_FUNC_SHIFT_CHANGE`, 30 `FN_BTN_FUNC_CONVERSION_LENS`, 31 `FN_BTN_FUNC_FLASH`, 32 `FN_BTN_FUNC_COUNT`
- **Group 68** (`efx_btn_cont`): 0 `EFX_BTN_CONT_FUNC_WIFI`, 1 `EFX_BTN_CONT_FUNC_APERTURE_PREVIEW`, 2 `EFX_BTN_CONT_FUNC_COUNT`
- **Group 69** (`manual_wb_area`): 0 `MANUAL_WB_AREA_ENTIRE_FRAME`, 1 `MANUAL_WB_AREA_SPOT`, 2 `MANUAL_WB_AREA_COUNT`
- **Group 70** (`playback_order`): 0 `PLAYBACK_ORDER_FILE_NUMBER`, 1 `PLAYBACK_ORDER_SH_DATETIME`, 2 `PLAYBACK_ORDER_COUNT`
- **Group 71** (`iso_step`): 0 `ISO_STEP_1EV`, 1 `ISO_STEP_1_3EV`, 2 `ISO_STEP_COUNT`
- **Group 72** (`lcd_brightness_mode`): 0 `LCD_BRIGHTNESS_MODE_AUTO`, 1 `LCD_BRIGHTNESS_MODE_MANUAL`, 2 `LCD_BRIGHTNESS_MODE_COUNT`
- **Group 74** (`zoom_running_status`): 0 `ZOOM_RUNNING_OPTICAL`, 1 `ZOOM_RUNNING_CENTER`, 2 `ZOOM_RUNNING_SR`, 3 `ZOOM_RUNNING_DZ`, 4 `ZOOM_RUNNING_AUTO_RESIZE`, 5 `ZOOM_RUNNING_COUNT`
- **Group 75** (`m_mode_one_press`): 0 `M_MODE_ONE_PRESS_AV`, 1 `M_MODE_ONE_PRESS_TV`, 2 `M_MODE_ONE_PRESS_PROGRAM`, 3 `M_MODE_ONE_PRESS_COUNT`
- **Group 76** (`m_mode_dial_setting`): 0 `M_MODE_DIAL_SETTING_VAR1`, 1 `M_MODE_DIAL_SETTING_VAR2`, 2 `M_MODE_DIAL_SETTING_COUNT`
- **Group 77** (`pb_mode_dial_setting`): 0 `PB_MODE_DIAL_SETTING_VAR1`, 1 `PB_MODE_DIAL_SETTING_VAR2`, 2 `PB_MODE_DIAL_SETTING_COUNT`
- **Group 79** (`intvl_composite_save_mode`): 0 `INTVL_COMP_SAVE_OFF`, 1 `INTVL_COMP_SAVE_ORIGINAL`, 2 `INTVL_COMP_SAVE_SYNTHESISES`, 3 `INTVL_COMP_SAVE_COUNT`
- **Group 80** (`snap_focal_len`): 0 `SNAP_FOCAL_LEN_AUTO`, 1 `SNAP_FOCAL_LEN_1M`, 2 `SNAP_FOCAL_LEN_1_5M`, 3 `SNAP_FOCAL_LEN_2M`, 4 `SNAP_FOCAL_LEN_2_5M`, 5 `SNAP_FOCAL_LEN_5M`, 6 `SNAP_FOCAL_LEN_INFI`, 7 `SNAP_FOCAL_LEN_COUNT`
- **Group 82** (`lens_status`): 0 `LENS_STATUS_RETRACTED`, 1 `LENS_STATUS_RETRACTING`, 2 `LENS_STATUS_EXTRACTING`, 3 `LENS_STATUS_EXTRACTED`
- **Group 86** (`nd_filter`): 0 `ND_FILTER_OFF`, 1 `ND_FILTER_AUTO`, 2 `ND_FILTER_ON`, 3 `ND_FILTER_COUNT`
- **Group 87** (`miniture_landscape`): 0 `MINITURE_HORIZON`, 1 `MINITURE_VERTICAL`, 2 `MINITURE_COUNT`
- **Group 88** (`flicker_reduction_mode`): 0 `FLICKER_REDUCTION_OFF`, 1 `FLICKER_REDUCTION_50HZ`, 2 `FLICKER_REDUCTION_60HZ`, 3 `FLICKER_REDUCTION_COUNT`
- **Group 89** (`focus_assist_mode`): 0 `FOCUS_ASSIST_OFF`, 1 `FOCUS_ASSIST_MODE1`, 2 `FOCUS_ASSIST_MODE2`, 3 `FOCUS_ASSIST_MODE3`, 4 `FOCUS_ASSIST_MODE4`, 5 `FOCUS_ASSIST_COUNT`
- **Group 90** (`focus_assist_mag_type`): 0 `FOCUS_ASSIST_MAG_TYPE_PARTIAL`, 1 `FOCUS_ASSIST_MAG_TYPE_FULL`, 2 `FOCUS_ASSIST_MAG_TYPE_COUNT`
- **Group 93** (`pict_size`): 0 `PICT_SIZE_RAW`, 1 `PICT_SIZE_RAW_JPEG`, 2 `PICT_SIZE_L`, 3 `PICT_SIZE_M`, 4 `PICT_SIZE_S`, 5 `PICT_SIZE_XS`, 6 `PICT_SIZE_COUNT`
- **Group 94** (`tav_auto_shift`): 0 `TAV_AUTO_SHIFT_OFF`, 1 `TAV_AUTO_SHIFT_AV`, 2 `TAV_AUTO_SHIFT_TV`, 3 `TAV_AUTO_SHIFT_PROGRAM`, 4 `TAV_AUTO_SHIFT_COUNT`
- **Group 95** (`afc_cont`): 0 `AFC_OFF`, 1 `AFC_AF`, 2 `AFC_NORMAL`, 3 `AFC_COUNT`
- **Group 96** (`ael_afl`): 0 `AEL_AFL_TYPE_OFF`, 1 `AEL_AFL_TYPE_AE`, 2 `AEL_AFL_TYPE_AF`, 3 `AEL_AFL_TYPE_AEAF`, 4 `AEL_AFL_TYPE_COUNT`
- **Group 101** (`img_dir_suffix`): 0 `DIR_SUFFIX_NORMAL`, 1 `DIR_SUFFIX_DATE`, 2 `DIR_SUFFIX_COUNT`
- **Group 102** (`crop_shooting`): 0 `CROP_SIZE_ORIGINAL`, 1 `CROP_SIZE_M`, 2 `CROP_SIZE_S`, 3 `CROP_SIZE_XS`, 4 `CROP_SIZE_COUNT`
- **Group 103** (`shift_crop_region`): 0 `CROP_REGION_CENTER`, 1 `CROP_REGION_LEFT`, 2 `CROP_REGION_RIGHT`, 3 `CROP_REGION_COUNT`
- **Group 104** (`program_line`): 0 `PROGRAM_LINE_NORMAL`, 1 `PROGRAM_LINE_OPEN_PRIORITY`, 2 `PROGRAM_LINE_LEGACY`, 3 `PROGRAM_LINE_COUNT`
- **Group 105** (`af_drive_mode`): 0 `AF_DRIVE_MODE_NORMAL`, 1 `AF_DRIVE_MODE_FAST`, 2 `AF_DRIVE_MODE_COUNT`
- **Group 108** (`wifi_auth_mode`): 0 `WIFI_AUTH_MODE_OPEN`, 1 `WIFI_AUTH_MODE_WEP`, 2 `WIFI_AUTH_MODE_WPA2`, 3 `WIFI_AUTH_MODE_COUNT`
- **Group 111** (`sys_error`): 0 `SYS_ERROR_NO_PROBLEM`, 65536 `SYS_ERROR_RECOVERABLE`, 65537 `SYS_ERROR_PROTECTED_CARD`, 65538 `SYS_ERROR_FORMAT_CARD`, 65539 `SYS_ERROR_FORMAT_INTERNAL_MEM`, 65540 `SYS_ERROR_INVALID_SH_DIAL`, 65541 `SYS_ERROR_NO_MEMORY`, 65542 `SYS_ERROR_FILE_NUMBER_OVER`, 65543 `SYS_ERROR_SLOW_CARD`, 131072 `SYS_ERROR_FATAL`, 131073 `SYS_ERROR_BATTERY_END`, 131074 `SYS_ERROR_CARD_EJECTED`, 131075 `SYS_ERROR_CARD_ACCESS_FAIL`, 131076 `SYS_ERROR_INTERNAL_MEM_ACCESS_FAIL`, 196608 `SYS_ERROR_EMERGENCY`, 196609 `SYS_ERROR_BATTERY_CHARGE_FAIL`, 196610 `SYS_ERROR_HIGH_TEMPERATURE`, 262144 `SYS_ERROR_INTERNAL`, 262145 `SYS_ERROR_UNEXPECTED_ERROR`, 262146 `SYS_ERROR_LENS_ERROR`, 262147 `SYS_ERROR_LENS_ZOOM_CNT_ENC`, 262148 `SYS_ERROR_LENS_ZOOM_DIR_ENC`, 262149 `SYS_ERROR_LENS_ZOOM_HP_ON`, 262150 `SYS_ERROR_LENS_ZOOM_HP_OFF`, 262151 `SYS_ERROR_LENS_FOCUS_HP_ON`, 262152 `SYS_ERROR_LENS_FOCUS_HP_OFF`
- **Group 112** (`result`): 0 `RESULT_SUCCESS`, 1 `RESULT_ERROR_SYS_ERROR_OCCURRED`, 2 `RESULT_ERROR_CARD_FORMAT_FAIL`, 3 `RESULT_ERROR_PROTECTED_FILE`, 4 `RESULT_ERROR_PROTECTED_CARD`, 5 `RESULT_ERROR_NO_FILE`, 6 `RESULT_ERROR_NO_CARD`, 7 `RESULT_ERROR_NO_COPY_FILE`, 8 `RESULT_ERROR_RECOGNITION_FAIL`, 9 `RESULT_ERROR_SKEW_CORR_CANT_APPLY`, 10 `RESULT_ERROR_RESIZE_CANT_APPLY`, 11 `RESULT_ERROR_TRIMMING_CANT_APPLY`, 12 `RESULT_ERROR_LEVEL_COMP_CANT_APPLY`, 13 `RESULT_ERROR_WB_COMP_CANT_APPLY`, 14 `RESULT_ERROR_MOVIE_SPLIT_CANT_APPLY`, 15 `RESULT_ERROR_COLOR_MOIRE_CANT_APPLY`, 16 `RESULT_ERROR_RAW_PROCESS_CANT_APPLY`, 17 `RESULT_ERROR_DPOF_NO_MEMORY`, 18 `RESULT_ERROR_DPOF_CANT_APPLY`, 19 `RESULT_ERROR_DPOF_TOO_MANY_PRINT`, 20 `RESULT_ERROR_FILE_NO_RESET_CANT_APPLY`, 21 `RESULT_ERROR_FILE_NO_RESET_CANT_APPLY_INMEM`, 22 `RESULT_ERROR_WIFI_SEND_CANT_APPLY`, 23 `RESULT_ERROR_WIFI_SEND_OVER_99`, 24 `RESULT_ERROR_CURRENTLY_NOT_AVAILABLE`, 25 `RESULT_ERROR_NO_BATTERY_FOR_FW_UPDATE`, 26 `RESULT_ERROR_NO_FW_FILE`, 27 `RESULT_ERROR_INCORRECT_FW_FILE`, 28 `RESULT_ERROR_FW_UPDATE_FAIL`, 29 `NUMOF_RESULT`
