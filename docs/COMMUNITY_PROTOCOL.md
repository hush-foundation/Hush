# Hush community protocol, version 1

This is the contract between the Hush app and a **community server**. The app side is finished
(Beta 0.7.0). The server is a separate program; anyone can write one that follows this page.

A community is a Discord-style space: categories, text / announcement / forum channels, roles with
permissions, moderation, questions before and after joining, pins, replies, @mentions and scheduled
messages. Unlike group chats, a community server **can read its messages** (like Discord). Group chats and
direct messages stay end-to-end encrypted and never touch a community server.

## 1. Transport

* The server runs a normal Hush link: Noise_XX over Tor, exactly like a friend. Use this crate:
  `hush::net` (`Net`, `Link`, `Ev`, `Tor`) and `hush::ident::load_or_create_key` for the server's key.
* **The community's identity is the server's public key.** The invite a person pastes into the app is
  `hushcom:<64 hex key>@<address>` where `<address>` is the server's `xxxx.onion:port`
  (the app also accepts it without the `hushcom:` prefix).
* Every frame is `bincode(ComFrame(String))` (see `hush::proto::ComFrame`): one UTF-8 JSON document, at most
  `COM_MAX` = 60,000 bytes. A bigger or malformed frame: drop the link.
* The client opens the link and sends `hello`. The server sees the person's public key from the handshake;
  **that key is their identity** in the community. Never trust a key written inside a document.
* Many clients per server; one link per client key (a newer link replaces an older one).

## 2. Documents

Every document is a JSON object with a string `"op"`. A request may carry `"rid"` (string, up to 24 chars);
the reply to it is `ok` or `err` with the same `rid`. Times are unix seconds. Ids are strings of up to 24
characters from `A-Za-z0-9_-`, chosen by the server. `pk` is 64 lowercase hex characters.
A client must ignore unknown fields and unknown `op`s; a server must too.

All text from the other side is untrusted. Limits the app applies when sending (the server should enforce them,
and may be stricter): message text 4000 characters, names 32, channel topic 200, community about 500,
rules 1500, question text 200, options 40 per question and 25 questions.

### 2.1 Client to server

| op | fields | notes |
|---|---|---|
| `hello` | `v:1`, `name` | first frame. `name` is the person's display name (up to 32). Server answers `welcome`. |
| `join` | `answers:{qid:value}` | value: text, an option id, or a list of option ids. Answers `you` (`member`, `pending` or `guest` with `err`). |
| `leave` | | leave the community (the server removes the member and sends `you` with `state:"guest"`). |
| `sync` | | ask for a full `sync` again. |
| `history` | `ch`, `before?` (message id), `limit?` (1-100, default 50), `thread?` (forum post id) | server answers `history`. Messages are returned oldest to newest. |
| `msg` | `ch`, `text`, `reply?`, `embed?`, `fwd?`, `thread?`, `at?` | send a message. `reply` = `{id,who,text}`. `embed` = `{u,t,d,s,i}` (link card built by the sender; the server only checks length and that `u`/`i` are `https` or `http` URLs). `fwd` = original author's name. `thread` = forum post id (replying inside a post). `at` = future unix time to **schedule** (needs the `SCHEDULE` permission); the reply is `ok` with `sched:{id,at}`. Otherwise the server broadcasts `msg`. |
| `post` | `ch`, `title`, `text`, `tags?:[string]`, `embed?` | new forum post. Broadcast as `msg` with `post:true`. |
| `del` | `id` | delete a message (own, or with `MANAGE_MESSAGES`). Broadcast `msg_del`. |
| `pin` | `id`, `on` | needs `PIN`. Broadcast `msg_pin`. |
| `sched_list` | | the person's own scheduled messages (all, with `MANAGE_MESSAGES`). Answers `sched`. |
| `sched_cancel` | `id` | |
| `nick` | `nick` | own nickname in this community ("" clears). |
| `kick` | `pk` | needs `KICK`. |
| `ban` | `pk`, `reason?` | needs `BAN`. Works on people who left too. |
| `unban` | `pk` | needs `BAN`. |
| `timeout` | `pk`, `until` | needs `TIMEOUT`. `until` = unix time, `0` clears. |
| `member_roles` | `pk`, `roles:[id]` | needs `MANAGE_ROLES`; cannot give roles above one's own highest role. |
| `owner` | `pk` | owner only: transfer ownership. |
| `community_set` | any of `name`, `about`, `color` (int ARGB), `icon` (one emoji or character), `rules`, `shots` (bool), `join:{mode,questions}`, `post:{questions}` | needs `MANAGE_COMMUNITY`. See 2.3. |
| `channel_set` | `id?`, `name`, `type`, `cat?`, `topic?`, `slow?`, `readonly?`, `pos?`, `perms?` | create (no `id`) or edit. Needs `MANAGE_CHANNELS`. |
| `channel_del` | `id` | |
| `cat_set` | `id?`, `name`, `pos?` | needs `MANAGE_CHANNELS`. |
| `cat_del` | `id` | channels in it become uncategorised. |
| `role_set` | `id?`, `name`, `color`, `perms`, `pos?`, `hoist?` | needs `MANAGE_ROLES`. |
| `role_del` | `id` | |
| `reqs` | | needs `APPROVE`. Answers `reqs`. |
| `bans` | | needs `BAN`. Answers `bans`. |
| `approve` / `deny` | `pk` | needs `APPROVE`. |
| `answers` | `answers:{qid:value}` | answers to the **after-joining** questions. The server applies the `roles` of the chosen options. |

### 2.2 Server to client

| op | fields |
|---|---|
| `welcome` | the public card, sent to everybody who says `hello`: `id` (server key), `name`, `about`, `color`, `icon`, `rules`, `owner` (pk), `members` (count), `join:{mode,questions}`, `you:{state}`. `state` is `guest`, `pending`, `member` or `banned` (with `reason`). Do not reveal channels or members to a `guest`. |
| `sync` | for members: everything the app needs. All community fields from `welcome` plus `shots`, `roles:[Role]`, `cats:[Cat]`, `channels:[Channel]`, `members:[Member]` (at most 500; the rest arrive as `member` documents), `you:{pk,roles,perms,timeout}`, `post:{questions,done}` (`done`: they already answered). |
| `you` | the person's own state changed: `state`, `roles`, `perms`, `timeout`, `reason?`. Also the answer to `join`, `leave`, a kick or a ban. |
| `msg` | `m:Message` (a new message, a post, or a delivered scheduled message) |
| `history` | `ch`, `thread?`, `msgs:[Message]`, `more:bool` |
| `msg_del` | `ch`, `id` |
| `msg_pin` | `ch`, `id`, `on` |
| `member` | `m:Member`, a join or a change |
| `member_del` | `pk`, `why` (`leave`, `kick`, `ban`) |
| `role`, `role_del` | `r:Role` / `id` |
| `channel`, `channel_del` | `c:Channel` / `id` (a channel's `my` mask is for the receiving person) |
| `cat`, `cat_del` | `c:Cat` / `id` |
| `community` | changed community fields |
| `reqs` | `list:[{pk,name,ts,answers:[{q,a}]}]` |
| `sched` | `list:[{id,ch,at,text}]` |
| `bans` | `list:[{pk,name,reason}]` |
| `ok` | `rid`, optional extra fields |
| `err` | `rid?`, `code` (`perm`, `rate`, `timeout`, `banned`, `not_found`, `bad`, `full`, `closed`), `text` (short, human readable) |

The app adds three local documents for itself that a server never sends: `_up`, `_down`, `_fail`.

### 2.3 Objects

```
Role     {id, name, color:int, perms:int, pos:int, hoist:bool}      higher pos = higher role
Cat      {id, name, pos}
Channel  {id, name, type:"text"|"announce"|"forum", cat:id|null, pos, topic, slow:seconds, readonly:bool,
          my:int (the receiving person's effective permissions in this channel), last:ts|0,
          perms:[{r:roleId, allow:int, deny:int}]  (only sent to people with MANAGE_CHANNELS)}
Member   {pk, name, nick, roles:[id], timeout:ts|0, online:bool, joined:ts}
Message  {id, ch, thread?, from:pk, name, ts, text, reply?:{id,who,text}, embed?:{u,t,d,s,i}, fwd?,
          pin?:bool, edited?, post?:bool, title?, tags?:[string], replies?:int, del?:bool}
Question {id, text, kind:"text"|"choice"|"multi", required:bool, options:[{id,label,roles?:[roleId]}]}
join     {mode:"open"|"questions"|"approval", questions:[Question]}
```

`name` inside a Message is the author's display name when it was sent. `text` uses Discord-style markdown
(`**bold**`, `*italic*`, `__underline__`, `~~strike~~`, `||spoiler||`, `` `code` ``, fenced code blocks, `> quote`,
`# heading`, `- list`, links), and mentions are written `@[Name|xxxxxxxx]` where `xxxxxxxx` is the **first 8 hex
characters of the person's pk**. The server stores text as is.

### 2.4 Permissions (bits of `perms`, `my` and role masks)

```
VIEW 1            SEND 2             MANAGE_MESSAGES 4   PIN 8              KICK 16
BAN 32            TIMEOUT 64         MANAGE_CHANNELS 128 MANAGE_ROLES 256   MANAGE_COMMUNITY 512
ADMIN 1024 (everything)              MENTION_EVERYONE 2048   SCHEDULE 4096  APPROVE 8192
EMBED 16384
```

The owner has everything. Effective permissions = the roles' masks ORed together, then the channel's
role overrides (`deny`, then `allow`), then a timed-out person loses `SEND`. A person may only act on someone whose
highest role is lower than their own; nobody may act on the owner. The server enforces all of this; the app
hides what you cannot do but never relies on that.

**Screenshot blocker.** `shots:true` asks every member's app to stop screenshots and screen recording while
that community is open (Android and Windows enforce it; Linux cannot). It is a request to well-behaved apps,
not a guarantee. Only `MANAGE_COMMUNITY` may change it.

### 2.5 Joining

1. `hello` then `welcome`. If `you.state` is `guest`, the app shows the name, about text, rules and the
   `join.questions`.
2. `join` with the answers. `mode:"open"`: the server makes them a member (`you` then `sync`).
   `mode:"questions"`: the same, but `join` is refused with `err bad` when a required question is unanswered.
   `mode:"approval"`: the server keeps them `pending` and sends `reqs` to people with `APPROVE`; `approve` makes
   them a member.
3. After the first `sync`, if `post.questions` is not empty and `post.done` is false, the app asks them
   and sends `answers`. Options with `roles` give those roles.

### 2.6 Server duties

Rate-limit every client (the app sends at most a few documents per second), reject unknown channels, keep
history (the app asks for the last 50 messages per channel it opens), send `msg` to everyone who can `VIEW` the
channel, never send channels a person cannot `VIEW`, and keep the owner's rights immutable except by `owner`.
