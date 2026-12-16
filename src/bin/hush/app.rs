use anyhow::{anyhow, bail, Result};
use blake2::{Blake2s256, Digest};
use hush::crypto::*;
use hush::ident::*;
use hush::net::{self, Ev, Link, Net};
use hush::media;
use hush::proto::*;
use hush::util::*;
use serde_json::json;
use std::collections::{HashMap, HashSet, VecDeque};
use std::io::Write;
use std::path::PathBuf;
use std::sync::{Arc, RwLock};
use tokio::io::AsyncReadExt;
use tokio::sync::mpsc::UnboundedSender;

const MAX_FILE: u64 = 4 * 1024 * 1024 * 1024;

#[derive(Clone, PartialEq, Eq, Hash, Debug)]
pub enum Key {
    Dm([u8; 32]),
    Group([u8; 16]),
    Chan(String, String),
}

#[derive(Clone, serde::Serialize, serde::Deserialize)]
pub struct Msg {
    pub ts: u64,
    pub who: String,
    pub col: usize,
    pub text: String,
    pub sys: bool,
    /// A picture, video, audio clip or file the chat can show.
    #[serde(default)]
    pub file: Option<FileRef>,
    /// How many extra times the same notice came in a row ("x3" in the chat).
    #[serde(default)]
    pub rep: u32,
    /// Message id (0 = none). Comes from the header the sender put in front of the text.
    #[serde(default)]
    pub id: u64,
    /// Public key (hex) of whoever wrote it; empty for old history and notices.
    #[serde(default)]
    pub by: String,
    #[serde(default)]
    pub pin: bool,
    /// Deleted for everyone: the text and file are gone, a note remains.
    #[serde(default)]
    pub del: bool,
}

#[derive(Clone, serde::Serialize, serde::Deserialize)]
pub struct FileRef {
    pub path: String,
    pub name: String,
    /// image | video | audio | file
    pub kind: String,
    pub size: u64,
}

pub struct Convo {
    pub key: Option<Key>,
    pub title: String,
    pub lines: Vec<Msg>,
    pub unread: u32,
    /// Counts messages from other people, so the app can raise a notification for each one.
    pub inc: u64,
}

pub enum Local {
    Offer { key: Key, path: PathBuf, name: String, size: u64, hash: [u8; 32] },
    Sent { fid: [u8; 16], err: Option<String> },
    ChanKey { server: String, chan: String, key: [u8; 32], pass: String, fresh: bool },
    Tor(std::result::Result<(u16, String), String>),
    Lan { pk: [u8; 32], addr: String },
    Err(String),
    ProfMedia { slot: String, res: std::result::Result<Vec<u8>, String> },
    Served(([u8; 32], [u8; 32])),
    Synced,
}

struct Conn {
    peer: [u8; 32],
    link: Link,
    initiator: [u8; 32],
}

enum InSt {
    Offered,
    Recv { f: std::fs::File, tmp: PathBuf, next: u32, got: u64, h: Blake2s256 },
    Done,
    Failed,
}

struct In {
    from: [u8; 32],
    key: Key,
    offer: Offer,
    st: InSt,
}

struct OutFile {
    path: PathBuf,
    key: Key,
}

enum Mode {
    Dm,
    Group { gid: [u8; 16], key: [u8; 32] },
    Chan { name: String, key: [u8; 32], aad: Vec<u8> },
}

/// Everything needed to push one message to wherever a conversation lives.
struct Out {
    ident: Arc<Ident>,
    links: Vec<Link>,
    mode: Mode,
}

impl Out {
    async fn emit(&self, kind: Kind, keep: bool, wait: bool) -> Result<[u8; 24]> {
        let mut nonce = [0u8; 24];
        let frame = match &self.mode {
            Mode::Dm => match kind {
                Kind::Text(t) => enc(&Peer::Text(t))?,
                Kind::Offer(o) => enc(&Peer::Offer(o))?,
                Kind::Get { fid, .. } => enc(&Peer::Get { fid })?,
                Kind::Chunk(c) => enc(&Peer::Chunk(c))?,
                Kind::Member { .. } | Kind::Leave => bail!("not applicable"),
            },
            Mode::Group { gid, key } => {
                let blob = mk_sealed(&self.ident, key, &aad_for_group(gid), kind)?;
                nonce.copy_from_slice(&blob[..24]);
                enc(&Peer::Sealed { gid: *gid, blob })?
            }
            Mode::Chan { name, key, aad } => {
                let blob = mk_sealed(&self.ident, key, aad, kind)?;
                nonce.copy_from_slice(&blob[..24]);
                enc(&C2S::Publish { chan: name.clone(), keep, blob })?
            }
        };
        for l in &self.links {
            if wait {
                l.send(frame.clone()).await?;
            } else {
                l.try_send(frame.clone());
            }
        }
        Ok(nonce)
    }
}


pub struct App {
    pub ident: Arc<Ident>,
    vault: Vault,
    store: Store,
    net: Net,
    dir: PathBuf,
    loc: UnboundedSender<Local>,
    allowed: Arc<RwLock<HashSet<[u8; 32]>>>,
    pub convos: Vec<Convo>,
    pub cur: usize,
    pub status: String,
    pub my_addr: Option<String>,
    pub tor: bool,
    /// off | starting | ready | failed: <why>
    pub tor_state: String,
    pub media_err: String,
    pub tor_cfg: Option<(PathBuf, u16, bool)>,
    pub listening: Option<u16>,
    conns: HashMap<u64, Conn>,
    by_peer: HashMap<[u8; 32], u64>,
    dialing: HashSet<[u8; 32]>,
    pending: HashMap<[u8; 32], Vec<Vec<u8>>>,
    seen: HashSet<[u8; 24]>,
    seen_q: VecDeque<[u8; 24]>,
    invites: Vec<([u8; 32], GroupInv, bool)>,
    incoming: Vec<In>,
    outgoing: HashMap<[u8; 16], OutFile>,
    streaming: HashMap<[u8; 16], u8>,
    dirty: bool,
    want: HashMap<[u8; 32], Dl>,
    serving: HashSet<([u8; 32], [u8; 32])>,
    /// This device's id (never leaves the device folder, differs between linked devices).
    dev_id: String,
    pres: HashMap<[u8; 32], Presence>,
    pres_at: HashMap<[u8; 32], u64>,
    /// Pairing code we handed out: (secret, expires, wrong tries).
    pair: Option<([u8; 16], u64, u8)>,
    pair_code: String,
    /// Pairing we started on this (new) device: (their key, secret, expires).
    pair_to: Option<([u8; 32], [u8; 16], u64)>,
    pair_state: String,
    pair_got: u8,
    /// After pairing or being removed, this device must restart; the engine stays frozen.
    paired: bool,
    force_dial: bool,
    /// Messages from community servers, waiting for the app to read them: (number, server key, JSON).
    com_in: std::collections::VecDeque<(u64, String, String)>,
    com_seq: u64,
    /// Who wrote the message that is about to be stored (set just before `push_at`).
    hint_by: String,
    /// Set after we were handed the main role: the matching chat history may follow.
    hist_ok: bool,
    sync_busy: u64,
    rx: HashMap<u8, (u32, Vec<u8>)>,
}

/// A profile picture / banner / effect we are downloading from a contact.
struct Dl {
    from: [u8; 32],
    size: usize,
    cap: usize,
    video: bool,
    next: u32,
    buf: Vec<u8>,
}

fn key_str(k: &Key) -> String {
    match k {
        Key::Dm(p) => format!("dm:{}", hex(p)),
        Key::Group(g) => format!("g:{}", hex(g)),
        Key::Chan(s, c) => format!("c:{s}/{c}"),
    }
}

fn parse_key(s: &str) -> Option<Key> {
    if let Some(h) = s.strip_prefix("dm:") {
        return unhex32(h).ok().map(Key::Dm);
    }
    if let Some(h) = s.strip_prefix("g:") {
        return unhex(h).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()).map(Key::Group);
    }
    let (a, b) = s.strip_prefix("c:")?.split_once('/')?;
    Some(Key::Chan(a.to_string(), b.to_string()))
}

fn kdf_pass() -> String {
    const A: &[u8] = b"abcdefghijklmnopqrstuvwxyz234567";
    let r: [u8; 24] = rand_bytes();
    let s: String = r.iter().map(|b| A[(*b as usize) % 32] as char).collect();
    s.as_bytes()
        .chunks(4)
        .map(|c| String::from_utf8_lossy(c).into_owned())
        .collect::<Vec<_>>()
        .join("-")
}

fn col_of(s: &str) -> usize {
    s.bytes().fold(7usize, |a, b| a.wrapping_mul(31).wrapping_add(b as usize)) % 6
}

fn valid_name(s: &str) -> bool {
    !s.is_empty() && s.len() <= 24 && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

fn split_invite(s: &str) -> Result<([u8; 32], Option<String>)> {
    let (id, addr) = match s.split_once('@') {
        Some((a, b)) => (a, Some(b.trim().to_string())),
        None => (s, None),
    };
    Ok((unhex32(id)?, addr.filter(|a| a.contains(':'))))
}

impl App {
    pub fn new(
        ident: Arc<Ident>,
        vault: Vault,
        store: Store,
        net: Net,
        dir: PathBuf,
        loc: UnboundedSender<Local>,
        allowed: Arc<RwLock<HashSet<[u8; 32]>>>,
    ) -> App {
        let dir2 = dir.clone();
        let mut a = App {
            ident,
            vault,
            store,
            net,
            dir,
            loc,
            allowed,
            convos: vec![Convo { key: None, title: "hush".into(), lines: vec![], unread: 0, inc: 0 }],
            cur: 0,
            status: String::new(),
            my_addr: None,
            tor: false,
            tor_state: "off".into(),
            media_err: String::new(),
            tor_cfg: None,
            listening: None,
            conns: HashMap::new(),
            by_peer: HashMap::new(),
            dialing: HashSet::new(),
            pending: HashMap::new(),
            seen: HashSet::new(),
            seen_q: VecDeque::new(),
            invites: vec![],
            incoming: vec![],
            outgoing: HashMap::new(),
            streaming: HashMap::new(),
            dirty: false,
            want: HashMap::new(),
            serving: HashSet::new(),
            dev_id: load_dev_id(&dir2),
            pres: HashMap::new(),
            pres_at: HashMap::new(),
            pair: None,
            pair_code: String::new(),
            pair_to: None,
            pair_state: String::new(),
            pair_got: 0,
            paired: false,
            force_dial: false,
            hint_by: String::new(),
            com_in: Default::default(),
            com_seq: 0,
            hist_ok: false,
            sync_busy: 0,
            rx: HashMap::new(),
        };
        let keys: Vec<Key> = a
            .vault
            .contacts
            .iter()
            .filter_map(|c| unhex32(&c.pk).ok().map(Key::Dm))
            .chain(a.vault.groups.iter().filter_map(|g| {
                unhex(&g.gid).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()).map(Key::Group)
            }))
            .chain(a.vault.chans.iter().map(|c| Key::Chan(c.server.clone(), c.name.clone())))
            .collect();
        for k in keys {
            a.idx_of(&k);
        }
        a.refresh_allowed();
        a.load_history();
        a.sys("Welcome to Hush. Nothing is stored on any server, and your vault is encrypted.");
        a
    }

    // ------------------------------------------------------------ helpers

    pub fn header(&self) -> String {
        let net = if self.tor { "tor" } else { "direct" };
        let n = self.by_peer.len();
        format!("{} · {} · {} link{}", fp(&self.ident.pk), net, n, if n == 1 { "" } else { "s" })
    }

    pub fn note_start(&mut self, id: &str) {
        let _ = id;
        self.sys("Welcome to Hush. Tap Add friend to paste an invite, or share yours from My invite.");
    }

    /// Run one line from the app (plain text is sent, "/word" is an internal action).
    pub async fn submit(&mut self, line: &str) {
        let line = line.trim();
        if line.is_empty() {
            return;
        }
        if line.starts_with('/') && !line.starts_with("//") {
            if let Err(e) = self.command(line).await {
                self.note(&format!("error: {e}"));
            }
        } else {
            let t = if line.starts_with("//") { line[1..].to_string() } else { line.to_string() };
            self.send_text(t).await;
        }
    }

    pub fn select(&mut self, i: usize) {
        if i < self.convos.len() {
            self.cur = i;
            self.convos[i].unread = 0;
        }
    }

    /// Everything the GUI needs, as JSON (messages only for the open chat).
    pub fn snapshot(&self) -> String {
        use serde_json::json;
        let kind = |k: &Option<Key>| match k {
            None => "home",
            Some(Key::Dm(_)) => "dm",
            Some(Key::Group(_)) => "group",
            Some(Key::Chan(..)) => "chan",
        };
        let convos: Vec<_> = self
            .convos
            .iter()
            .enumerate()
            .map(|(i, c)| {
                let online = matches!(&c.key, Some(Key::Dm(pk)) if self.by_peer.contains_key(pk));
                let last: String = c.lines.last().map(|m| m.text.chars().take(60).collect()).unwrap_or_default();
                let (gcolor, gicon) = match &c.key {
                    Some(Key::Group(g)) => self.group(g).map(|g| (g.color, g.icon)).unwrap_or((0, 0)),
                    _ => (0, 0),
                };
                let (pres, gpic) = match &c.key {
                    Some(Key::Dm(pk)) => (self.pres_json(pk), serde_json::Value::Null),
                    Some(Key::Group(g)) => (
                        serde_json::Value::Null,
                        self.group(g)
                            .and_then(|g| g.pic)
                            .filter(|r| self.media_path(&r.hash).exists())
                            .map(|r| json!(hex(&r.hash)))
                            .unwrap_or(serde_json::Value::Null),
                    ),
                    _ => (serde_json::Value::Null, serde_json::Value::Null),
                };
                json!({"i":i,"title":c.title,"kind":kind(&c.key),"unread":c.unread,"online":online,"last":last,
                    "pk": match &c.key { Some(Key::Dm(pk)) => hex(pk), _ => String::new() },
                    "ttl": self.ttl_of(&c.key), "gcolor": gcolor, "gicon": gicon,
                    "mute": self.mute_left(&c.key), "inc": c.inc, "key": c.key.as_ref().map(key_str).unwrap_or_default(), "pres": pres, "gpic": gpic})
            })
            .collect();
        let lines: Vec<_> = self.convos[self.cur]
            .lines
            .iter()
            .rev()
            .take(300)
            .rev()
            .map(|m| json!({"ts":m.ts,"who":m.who,"col":m.col,"text":m.text,"sys":m.sys,"file":m.file,"rep":m.rep,"id":m.id,"by":m.by,"pin":m.pin,"del":m.del}))
            .collect();
        let pins: Vec<_> = self.convos[self.cur]
            .lines
            .iter()
            .filter(|m| m.pin && !m.del)
            .rev()
            .take(50)
            .map(|m| json!({"id":m.id,"ts":m.ts,"who":m.who,"text":m.text}))
            .collect();
        let me_h = hex(&self.ident.pk);
        let group = match &self.convos[self.cur].key {
            Some(Key::Group(gid)) => self.group(gid).map(|g| {
                let role = |p: &str| if g.owner == p { "owner" } else if g.admins.iter().any(|a| a == p) { "admin" } else { "member" };
                let members: Vec<_> = g
                    .members
                    .iter()
                    .map(|m| {
                        let online = unhex32(&m.pk).map(|p| self.by_peer.contains_key(&p)).unwrap_or(false);
                        json!({"pk":m.pk,"name":self.name_hex(&m.pk),"role":role(&m.pk),"muted":self.mute_until(&g, &m.pk),
                            "online":online,"friend":unhex32(&m.pk).map(|p| self.is_contact(&p)).unwrap_or(false)})
                    })
                    .collect();
                let banned: Vec<_> = g.banned.iter().map(|b| json!({"pk":b,"name":self.name_hex(b)})).collect();
                let pic = g.pic.as_ref().filter(|r| self.media_path(&r.hash).exists()).map(|r| hex(&r.hash));
                json!({"gid":g.gid,"name":g.name,"about":g.about,"color":g.color,"icon":g.icon,"shots":g.shots,"pic":pic,
                    "owner":g.owner,"role":role(&me_h),"legacy":g.owner.is_empty(),"members":members,"banned":banned})
            }),
            _ => None,
        };
        let sched: Vec<_> = match &self.convos[self.cur].key {
            Some(k) => {
                let ks = key_str(k);
                self.vault.sched.iter().filter(|s| s.key == ks).map(|s| json!({"id":s.id.to_string(),"text":s.text,"at":s.at})).collect()
            }
            None => vec![],
        };
        let people = |v: &Vec<String>| -> Vec<serde_json::Value> {
            v.iter().map(|p| json!({"pk":p,"name":self.name_hex(p)})).collect()
        };
        let contacts: Vec<_> = self
            .vault
            .contacts
            .iter()
            .map(|c| json!({"name":c.name,"fp":unhex32(&c.pk).map(|p| fp(&p)).unwrap_or_default(),"pk":c.pk,"state":c.state,
                "pres": unhex32(&c.pk).map(|p| self.pres_json(&p)).unwrap_or(serde_json::Value::Null),
                "profile": self.pjson(self.vault.profiles.get(&c.pk))}))
            .collect();
        let addr = self.my_addr.clone().unwrap_or_default();
        json!({
            "cur": self.cur, "header": self.header(), "fp": fp(&self.ident.pk),
            "id": hex(&self.ident.pk), "invite": if addr.is_empty() { hex(&self.ident.pk) } else { format!("{}@{}", hex(&self.ident.pk), addr) },
            "addr": addr, "tor": self.tor, "torState": self.tor_state, "merr": self.media_err, "status": self.status, "tz": self.vault.tz, "socks": self.net.socks.load(std::sync::atomic::Ordering::Relaxed),
            "contacts": contacts, "convos": convos, "lines": lines, "pins": pins, "coms": self.coms_json(), "comEv": self.com_in.iter().map(|(s, p, j)| json!({"s": s, "pk": p, "j": j})).collect::<Vec<_>>(), "requests": self.requests_json(),
            "group": group, "sched": sched, "blocked": people(&self.vault.blocked), "ignored": people(&self.vault.ignored),
            "autoMedia": !self.vault.no_auto_media,
            "myPres": {"status":self.vault.pres.status,"kind":self.vault.pres.kind,"text":self.vault.pres.text,"since":self.vault.pres.since},
            "standby": !self.active(), "devId": self.dev_id, "myPk": me_h, "restart": self.paired,
            "devs": self.vault.devs.iter().map(|d| json!({"id":d.id,"name":d.name,"me":d.id==self.dev_id,"main":d.id==self.vault.main,
                "online": d.id != self.dev_id && self.by_peer.contains_key(&self.ident.pk)})).collect::<Vec<_>>(),
            "pair": {"code": if self.pair.is_some() { self.pair_code.clone() } else { String::new() },
                "exp": self.pair.map(|p| p.1).unwrap_or(0), "state": self.pair_state},
            "me": self.pjson(Some(&self.vault.profile))
        })
        .to_string()
    }

    pub fn tz(&self) -> i32 {
        self.vault.tz
    }

    fn title(&self, k: &Key) -> String {
        match k {
            Key::Dm(pk) => format!("@{}", self.name_of(pk)),
            Key::Group(g) => {
                let id = hex(g);
                let n = self.vault.groups.iter().find(|x| x.gid == id).map(|x| x.name.clone());
                format!("◆ {}", n.unwrap_or_else(|| "group".into()))
            }
            Key::Chan(s, c) => format!("# {c} · {s}"),
        }
    }

    fn name_of(&self, pk: &[u8; 32]) -> String {
        if *pk == self.ident.pk {
            return "you".into();
        }
        let h = hex(pk);
        if let Some(c) = self.vault.contacts.iter().find(|c| c.pk == h) {
            return c.name.clone();
        }
        if let Some(s) = self.vault.servers.iter().find(|c| c.pk == h) {
            return s.name.clone();
        }
        format!("~{}", &fp(pk)[..9])
    }

    fn idx_of(&mut self, k: &Key) -> usize {
        if let Some(i) = self.convos.iter().position(|c| c.key.as_ref() == Some(k)) {
            return i;
        }
        let title = self.title(k);
        self.convos.push(Convo { key: Some(k.clone()), title, lines: vec![], unread: 0, inc: 0 });
        self.convos.len() - 1
    }

    fn put(&mut self, i: usize, who: &str, text: &str, sys: bool) {
        self.put_at(i, now(), who, text, sys, false);
    }

    /// `ts` is the sender's signed timestamp (capped at "now"). `dedupe` drops relay replays.
    fn put_at(&mut self, i: usize, ts: u64, who: &str, text: &str, sys: bool, dedupe: bool) {
        let text: String = clean_text(text).chars().take(MAX_TEXT * 2).collect();
        let who = clean(who);
        let ts = ts.min(now());
        let by = if sys { String::new() } else if who == "you" { hex(&self.ident.pk) } else { std::mem::take(&mut self.hint_by) };
        let id = if sys { 0 } else { split_head(&text).and_then(|(h, _)| h["i"].as_u64()).unwrap_or(0) };
        let unread = i != self.cur;
        let c = &mut self.convos[i];
        if sys && c.lines.last().map_or(false, |m| m.sys && m.text == text) {
            // the same notice again: count it instead of repeating it
            if let Some(m) = c.lines.last_mut() {
                m.rep = m.rep.saturating_add(1);
            }
            self.dirty = true;
            return;
        }
        if id != 0 && c.lines.iter().rev().take(2000).any(|m| m.id == id && m.by == by) {
            return; // the same message again (a replay)
        }
        if dedupe
            && c.lines.iter().rev().take(300).any(|m| !m.sys && m.who == who && m.text == text && m.ts.abs_diff(ts) <= 5)
        {
            return;
        }
        let pos = c.lines.iter().rposition(|m| m.ts <= ts).map_or(0, |p| p + 1);
        let col = col_of(&who);
        if !sys && who != "you" {
            c.inc += 1;
        }
        c.lines.insert(pos, Msg { ts, who, col, text, sys, file: None, rep: 0, id, by, pin: false, del: false });
        if c.lines.len() > 2000 {
            c.lines.drain(..500);
        }
        if unread {
            c.unread += 1;
        }
        self.dirty = true;
    }

    fn push(&mut self, k: &Key, who: &str, text: &str, sys: bool) {
        let i = self.idx_of(k);
        self.put(i, who, text, sys);
    }

    fn push_at(&mut self, k: &Key, ts: u64, who: &str, text: &str) {
        let i = self.idx_of(k);
        self.put_at(i, ts, who, text, false, matches!(k, Key::Chan(..)));
    }

    fn sys(&mut self, text: &str) {
        self.put(0, "", text, true);
    }

    /// Note shown in the chat you're looking at.
    fn note(&mut self, text: &str) {
        let i = self.cur;
        self.put(i, "", text, true);
    }

    fn refresh_allowed(&mut self) {
        let mut s: HashSet<[u8; 32]> = HashSet::new();
        for c in &self.vault.contacts {
            if let Ok(p) = unhex32(&c.pk) {
                s.insert(p);
            }
        }
        for g in &self.vault.groups {
            for m in &g.members {
                if let Ok(p) = unhex32(&m.pk) {
                    s.insert(p);
                }
            }
        }
        s.remove(&self.ident.pk);
        if let Ok(mut w) = self.allowed.write() {
            *w = s;
        }
    }

    fn save(&mut self) {
        if self.paired {
            return; // the account was replaced: wait for the restart
        }
        self.refresh_allowed();
        if let Err(e) = self.store.save(&self.vault) {
            self.sys(&format!("could not save vault: {e}"));
        }
    }

    fn dup(&mut self, blob: &[u8]) -> bool {
        let Some(n) = blob.get(..24).and_then(|b| <[u8; 24]>::try_from(b).ok()) else {
            return true;
        };
        if !self.seen.insert(n) {
            return true;
        }
        self.seen_q.push_back(n);
        if self.seen_q.len() > 8192 {
            if let Some(o) = self.seen_q.pop_front() {
                self.seen.remove(&o);
            }
        }
        false
    }

    fn mark(&mut self, n: [u8; 24]) {
        if n != [0u8; 24] {
            self.seen.insert(n);
            self.seen_q.push_back(n);
        }
    }

    fn contact_pk(&self, name: &str) -> Option<[u8; 32]> {
        self.vault
            .contacts
            .iter()
            .find(|c| c.name.eq_ignore_ascii_case(name))
            .and_then(|c| unhex32(&c.pk).ok())
    }

    fn dial(&mut self, pk: [u8; 32], addr: String) {
        if self.is_blocked(&pk) || self.by_peer.contains_key(&pk) || !self.dialing.insert(pk) {
            return;
        }
        let n = self.net.clone();
        tokio::spawn(net::dial(addr, n, pk));
    }

    fn group(&self, gid: &[u8; 16]) -> Option<GroupRec> {
        let h = hex(gid);
        self.vault.groups.iter().find(|g| g.gid == h).cloned()
    }

    fn out_for(&self, k: &Key) -> Result<Out> {
        let ident = self.ident.clone();
        match k {
            Key::Dm(pk) => {
                let id = self.by_peer.get(pk).ok_or_else(|| anyhow!("not connected"))?;
                Ok(Out { ident, links: vec![self.conns[id].link.clone()], mode: Mode::Dm })
            }
            Key::Group(gid) => {
                let g = self.group(gid).ok_or_else(|| anyhow!("unknown group"))?;
                let key = unhex32(&g.key)?;
                let host = g.star_host.as_deref().and_then(|h| unhex32(h).ok());
                let mut links = vec![];
                for m in &g.members {
                    let Ok(p) = unhex32(&m.pk) else { continue };
                    if p == self.ident.pk {
                        continue;
                    }
                    if let Some(h) = host {
                        if h != self.ident.pk && p != h {
                            continue;
                        }
                    }
                    if let Some(id) = self.by_peer.get(&p) {
                        links.push(self.conns[id].link.clone());
                    }
                }
                Ok(Out { ident, links, mode: Mode::Group { gid: *gid, key } })
            }
            Key::Chan(server, chan) => {
                let s = self.vault.servers.iter().find(|s| &s.name == server).ok_or_else(|| anyhow!("unknown server"))?;
                let spk = unhex32(&s.pk)?;
                let rec = self
                    .vault
                    .chans
                    .iter()
                    .find(|c| &c.server == server && &c.name == chan)
                    .ok_or_else(|| anyhow!("unknown channel"))?;
                let id = self.by_peer.get(&spk).ok_or_else(|| anyhow!("server not connected"))?;
                Ok(Out {
                    ident,
                    links: vec![self.conns[id].link.clone()],
                    mode: Mode::Chan { name: chan.clone(), key: unhex32(&rec.key)?, aad: aad_for_chan(&spk, chan) },
                })
            }
        }
    }


    // ------------------------------------------------------------ people and groups (0.6)

    fn name_hex(&self, h: &str) -> String {
        unhex32(h).map(|p| self.name_of(&p)).unwrap_or_else(|_| h.chars().take(8).collect())
    }

    fn is_blocked(&self, pk: &[u8; 32]) -> bool {
        let h = hex(pk);
        self.vault.blocked.iter().any(|b| *b == h)
    }

    fn is_ignored(&self, pk: &[u8; 32]) -> bool {
        let h = hex(pk);
        self.vault.ignored.iter().any(|b| *b == h)
    }

    /// Take a conversation out of the list (the home page stays).
    fn remove_convo(&mut self, k: &Key) {
        if let Some(i) = self.convos.iter().position(|c| c.key.as_ref() == Some(k)) {
            self.convos.remove(i);
            if self.cur == i {
                self.cur = 0;
            } else if self.cur > i {
                self.cur -= 1;
            }
            self.dirty = true;
        }
    }

    fn drop_link(&mut self, pk: &[u8; 32]) {
        if let Some(id) = self.by_peer.remove(pk) {
            self.conns.remove(&id);
        }
        self.dialing.remove(pk);
        self.pending.remove(pk);
    }

    /// End a friendship on our side (nothing is sent).
    fn remove_friend(&mut self, pk: &[u8; 32]) {
        let h = hex(pk);
        self.vault.contacts.retain(|c| c.pk != h);
        self.vault.requests.retain(|r| r.pk != h);
        self.vault.profiles.remove(&h);
        self.remove_convo(&Key::Dm(*pk));
        self.save();
        self.gc_media();
    }

    fn block(&mut self, pk: [u8; 32]) {
        if pk == self.ident.pk {
            return;
        }
        let h = hex(&pk);
        if !self.vault.blocked.contains(&h) {
            self.vault.blocked.push(h.clone());
        }
        self.vault.ignored.retain(|x| *x != h);
        self.drop_link(&pk);
        self.remove_friend(&pk);
    }

    fn mute_until(&self, g: &GroupRec, pk: &str) -> u64 {
        let t = now();
        g.muted.iter().find(|(p, u)| p == pk && *u > t).map(|(_, u)| *u).unwrap_or(0)
    }

    fn group_state(&self, g: &GroupRec, removed: Vec<[u8; 32]>) -> Option<GroupState> {
        let pk = |h: &String| unhex32(h).ok();
        Some(GroupState {
            gid: unhex(&g.gid).ok().and_then(|v| <[u8; 16]>::try_from(v).ok())?,
            epoch: g.epoch,
            key: unhex32(&g.key).ok()?,
            name: g.name.clone(),
            about: g.about.clone(),
            color: g.color,
            icon: g.icon,
            shots: g.shots,
            owner: pk(&g.owner)?,
            admins: g.admins.iter().filter_map(pk).collect(),
            members: g.members.iter().filter_map(|m| pk(&m.pk).map(|p| (p, m.addr.clone()))).collect(),
            removed,
            banned: g.banned.iter().filter_map(pk).collect(),
            muted: g.muted.iter().filter_map(|(p, u)| pk(p).map(|p| (p, *u))).collect(),
            pic: g.pic.clone(),
        })
    }

    /// Send the current state of a group to every member we can reach right now.
    fn sync_group(&self, gid: &[u8; 16], removed: Vec<[u8; 32]>) {
        let Some(g) = self.group(gid) else { return };
        let Some(st) = self.group_state(&g, removed) else { return };
        for m in &g.members {
            if let Ok(p) = unhex32(&m.pk) {
                if p != self.ident.pk {
                    self.send_to(p, &Peer::GroupSync(st.clone()));
                }
            }
        }
    }

    /// A member reconnected: if we run the group, bring them up to date.
    fn sync_group_to(&self, peer: [u8; 32]) {
        let me = hex(&self.ident.pk);
        let ph = hex(&peer);
        for g in &self.vault.groups {
            if g.is_admin(&me) && g.members.iter().any(|m| m.pk == ph) {
                if let Some(st) = self.group_state(g, vec![]) {
                    self.send_to(peer, &Peer::GroupSync(st));
                }
            }
        }
    }

    fn on_group_sync(&mut self, peer: [u8; 32], mut st: GroupState) {
        st.sanitize();
        let me = hex(&self.ident.pk);
        let ph = hex(&peer);
        let gid = st.gid;
        let Some(idx) = self.vault.groups.iter().position(|g| g.gid == hex(&gid)) else { return };
        let old = self.vault.groups[idx].clone();
        if !old.is_admin(&ph) || st.epoch < old.epoch {
            return;
        }
        let from_owner = old.owner == ph;
        let hexes = |v: &[[u8; 32]]| -> Vec<String> {
            let mut o: Vec<String> = v.iter().map(|p| hex(p)).collect();
            o.sort();
            o
        };
        let mut old_admins = old.admins.clone();
        old_admins.sort();
        let new_admins = hexes(&st.admins);
        let new_owner = hex(&st.owner);
        // only the owner may change the owner, the admins and the screenshot switch
        if !from_owner && (new_owner != old.owner || new_admins != old_admins || st.shots != old.shots) {
            return;
        }
        let removed = hexes(&st.removed);
        for r in &removed {
            if *r == old.owner || (!from_owner && old.admins.contains(r)) {
                return;
            }
        }
        let key_changes = st.epoch > old.epoch;
        if !key_changes && hex(&st.key) != old.key {
            return;
        }
        let banned = hexes(&st.banned);
        let t = now();
        let mut members: Vec<Member> = old.members.clone();
        for (p, a) in &st.members {
            let h = hex(p);
            if removed.contains(&h) || banned.contains(&h) {
                continue;
            }
            let a = a.clone().filter(|a| a.len() < 200);
            match members.iter_mut().find(|m| m.pk == h) {
                Some(m) => {
                    if m.addr.is_none() {
                        m.addr = a;
                    }
                }
                None => members.push(Member { pk: h, addr: a }),
            }
        }
        members.retain(|m| !removed.contains(&m.pk) && !banned.contains(&m.pk));
        let key = Key::Group(gid);
        if !members.iter().any(|m| m.pk == me) {
            // we were taken out: forget the group
            self.vault.groups.remove(idx);
            self.remove_convo(&key);
            self.save();
            self.sys(&format!("You were removed from “{}”", old.name));
            return;
        }
        let gr = &mut self.vault.groups[idx];
        gr.name = st.name.clone();
        gr.about = st.about.clone();
        gr.color = st.color;
        gr.icon = st.icon;
        gr.shots = st.shots;
        gr.owner = new_owner.clone();
        gr.admins = new_admins.clone();
        gr.banned = banned;
        gr.muted = st.muted.iter().filter(|(_, u)| *u > t).map(|(p, u)| (hex(p), *u)).collect();
        gr.members = members;
        gr.pic = st.pic.clone();
        if key_changes {
            gr.key = hex(&st.key);
            gr.epoch = st.epoch;
        }
        let new = gr.clone();
        self.save();
        if let Some(r) = new.pic.clone() {
            self.want_pic(peer, r);
        }
        if new.pic != old.pic {
            self.gc_media();
        }
        let by = self.name_of(&peer);
        let mut notes: Vec<String> = vec![];
        if new.name != old.name {
            notes.push(format!("{by} renamed the group to “{}”", new.name));
        }
        if new.shots != old.shots {
            notes.push(if new.shots { "Screenshots are now blocked in this chat".into() } else { "Screenshots are allowed again".into() });
        }
        if new.owner != old.owner {
            notes.push(format!("{} is now the owner", self.name_hex(&new.owner)));
        }
        for a in new.admins.iter().filter(|a| !old.admins.contains(a)) {
            notes.push(format!("{} is now an admin", self.name_hex(a)));
        }
        for r in &removed {
            notes.push(format!("{} was removed from the group", self.name_hex(r)));
        }
        for (p, u) in &new.muted {
            if !old.muted.iter().any(|(q, v)| q == p && v == u) {
                notes.push(format!("{} was timed out", self.name_hex(p)));
            }
        }
        for n in notes {
            self.push(&key, "", &n, true);
        }
        let i = self.idx_of(&key);
        self.convos[i].title = self.title(&key);
        self.dirty = true;
    }

    fn on_kicked(&mut self, peer: [u8; 32], gid: [u8; 16], ban: bool) {
        let Some(idx) = self.vault.groups.iter().position(|g| g.gid == hex(&gid)) else { return };
        if !self.vault.groups[idx].is_admin(&hex(&peer)) || hex(&self.ident.pk) == self.vault.groups[idx].owner {
            return;
        }
        let g = self.vault.groups.remove(idx);
        self.remove_convo(&Key::Group(gid));
        self.save();
        self.sys(&format!("You were {} “{}”", if ban { "banned from" } else { "removed from" }, g.name));
    }

    /// The group in the open chat, if it is a group and we may run it.
    fn admin_group(&self) -> Result<GroupRec> {
        let Some(Key::Group(gid)) = self.convos[self.cur].key.clone() else { bail!("open a group chat first") };
        let g = self.group(&gid).ok_or_else(|| anyhow!("unknown group"))?;
        if !g.is_admin(&hex(&self.ident.pk)) {
            bail!("only the owner or an admin can do that");
        }
        Ok(g)
    }

    /// Change a group we run, tell the members, and refresh the chat title.
    fn edit_group(&mut self, gid: [u8; 16], removed: Vec<[u8; 32]>, f: impl FnOnce(&mut GroupRec)) {
        let h = hex(&gid);
        if let Some(g) = self.vault.groups.iter_mut().find(|g| g.gid == h) {
            f(g);
        }
        self.save();
        self.sync_group(&gid, removed);
        let k = Key::Group(gid);
        let i = self.idx_of(&k);
        self.convos[i].title = self.title(&k);
        self.dirty = true;
    }

    fn remove_member(&mut self, gid: [u8; 16], target: [u8; 32], ban: bool) -> Result<()> {
        let g = self.admin_group()?;
        let me = hex(&self.ident.pk);
        let t = hex(&target);
        if t == me || t == g.owner {
            bail!("you cannot remove the owner or yourself (use Leave group)");
        }
        if g.admins.contains(&t) && g.owner != me {
            bail!("only the owner can remove an admin");
        }
        if !g.members.iter().any(|m| m.pk == t) {
            bail!("they are not in this group");
        }
        self.send_to(target, &Peer::Kicked { gid, ban });
        let name = self.name_of(&target);
        self.edit_group(gid, vec![target], |g| {
            g.members.retain(|m| m.pk != t);
            g.admins.retain(|a| *a != t);
            g.muted.retain(|(p, _)| *p != t);
            if ban && !g.banned.contains(&t) {
                g.banned.push(t.clone());
            }
            // a new key, so the person removed cannot read what is said from now on
            let nk: [u8; 32] = rand_bytes();
            g.key = hex(&nk);
            g.epoch += 1;
        });
        self.push(&Key::Group(gid), "", &format!("{name} was {} the group", if ban { "banned from" } else { "removed from" }), true);
        Ok(())
    }

    fn view_kind_of(&self, name: &str, size: u64) -> Option<&'static str> {
        let k = media::view_kind(name)?;
        (size <= media::view_cap(k)).then_some(k)
    }

    fn put_file(&mut self, k: &Key, ts: u64, who: &str, file: FileRef) {
        let i = self.idx_of(k);
        let unread = i != self.cur;
        let who = clean(who);
        let col = col_of(&who);
        let text = format!("📎 {}", clean(&file.name));
        let c = &mut self.convos[i];
        let pos = c.lines.iter().rposition(|m| m.ts <= ts).map_or(0, |p| p + 1);
        if who != "you" {
            c.inc += 1;
        }
        c.lines.insert(pos, Msg { ts: ts.min(now()), who, col, text, sys: false, file: Some(file), rep: 0, id: 0, by: String::new(), pin: false, del: false });
        if unread {
            c.unread += 1;
        }
        self.dirty = true;
    }

    /// Send every scheduled message whose time has come.
    pub async fn run_sched(&mut self) -> bool {
        if !self.active() || self.paired {
            return false;
        }
        let t = now();
        let due: Vec<Sched> = self.vault.sched.iter().filter(|s| s.at <= t).cloned().collect();
        if due.is_empty() {
            return false;
        }
        self.vault.sched.retain(|s| s.at > t);
        self.save();
        for s in due {
            let Some(key) = parse_key(&s.key) else { continue };
            let Key::Group(gid) = &key else { continue };
            let muted = self.group(gid).map_or(0, |g| self.mute_until(&g, &hex(&self.ident.pk)));
            if muted > 0 {
                self.push(&key, "", "A scheduled message was not sent: you are timed out", true);
                continue;
            }
            match self.out_for(&key) {
                Ok(out) => match out.emit(Kind::Text(s.text.clone()), true, false).await {
                    Ok(n) => {
                        self.mark(n);
                        self.push(&key, "you", &s.text, false);
                    }
                    Err(e) => self.push(&key, "", &format!("A scheduled message failed: {e}"), true),
                },
                Err(e) => self.push(&key, "", &format!("A scheduled message failed: {e}"), true),
            }
        }
        true
    }

    // ------------------------------------------------------------ network events

    pub async fn on_net(&mut self, e: Ev) {
        match e {
            Ev::Up { id, peer, link, inbound } => self.on_up(id, peer, link, inbound),
            Ev::Frame { id, data } => self.on_frame(id, data).await,
            Ev::Down { id } => {
                if let Some(c) = self.conns.remove(&id) {
                    self.want.retain(|_, d| d.from != c.peer);
                    if self.by_peer.get(&c.peer) == Some(&id) {
                        self.by_peer.remove(&c.peer);
                        self.pres.remove(&c.peer);
                        if self.is_com(&c.peer) {
                            self.com_push(&c.peer, r#"{"op":"_down"}"#.into());
                            return;
                        }
                        if c.peer == self.ident.pk {
                            return; // our other device: no chat for it
                        }
                        let n = self.name_of(&c.peer);
                        self.push(&Key::Dm(c.peer), "", &format!("○ {n} disconnected"), true);
                    }
                }
            }
            Ev::Fail { peer, why } => {
                self.dialing.remove(&peer);
                if peer == self.ident.pk {
                    return; // our other device is just offline
                }
                if self.is_com(&peer) {
                    self.com_push(&peer, json!({"op": "_fail", "why": clean(&why)}).to_string());
                    return;
                }
                if matches!(self.pair_to, Some((p, _, _)) if p == peer) {
                    self.pair_to = None;
                    self.pair_state = format!("failed: could not reach the other device ({})", clean(&why));
                    return;
                }
                let n = self.name_of(&peer);
                self.sys(&format!("could not reach {n}: {}", clean(&why)));
            }
        }
    }

    fn on_up(&mut self, id: u64, peer: [u8; 32], link: Link, inbound: bool) {
        self.dialing.remove(&peer);
        if self.paired {
            return;
        }
        if peer == self.ident.pk {
            // another device holding this account: only if we linked it ourselves
            if self.sibling().is_none() {
                return;
            }
            if let Some(old) = self.by_peer.get(&peer).copied() {
                self.conns.remove(&old);
            }
            self.conns.insert(id, Conn { peer, link, initiator: peer });
            self.by_peer.insert(peer, id);
            self.send_hello();
            return;
        }
        if !self.active() {
            return; // standby: only our other device may connect
        }
        if self.is_blocked(&peer) {
            return; // blocked people cannot reach us at all
        }
        if let Some((pk, secret, _)) = self.pair_to {
            if pk == peer {
                let name: String = "New device".into();
                self.conns.insert(id, Conn { peer, link, initiator: self.ident.pk });
                self.by_peer.insert(peer, id);
                self.pair_state = "waiting".into();
                self.send_to(peer, &Peer::Pair { secret, dev: self.dev_id.clone(), name, addr: self.my_addr.clone() });
                return;
            }
        }
        let listed = self.is_listed(&peer);
        if !listed && self.conns.values().filter(|c| !self.is_listed(&c.peer)).count() >= 8 {
            return; // too many strangers at once: drop this link
        }
        let initiator = if inbound { peer } else { self.ident.pk };
        if let Some(old) = self.by_peer.get(&peer).copied() {
            let oi = self.conns.get(&old).map(|c| c.initiator);
            if matches!(oi, Some(o) if o < initiator) {
                return; // the other connection wins; this link is dropped
            }
            self.conns.remove(&old);
        }
        self.conns.insert(id, Conn { peer, link: link.clone(), initiator });
        self.by_peer.insert(peer, id);
        if self.is_com(&peer) {
            self.com_push(&peer, r#"{"op":"_up"}"#.into());
            return;
        }
        let name = self.name_of(&peer);
        if let Some(s) = self.vault.servers.iter().find(|s| s.pk == hex(&peer)).cloned() {
            self.sys(&format!("● connected to server {}", s.name));
            let joins: Vec<String> =
                self.vault.chans.iter().filter(|c| c.server == s.name).map(|c| c.name.clone()).collect();
            for c in joins {
                if let Ok(b) = enc(&C2S::Join(c)) {
                    link.try_send(b);
                }
            }
            return;
        }
        if !listed {
            self.send_profile(peer); // text only: lets them preview us before sending a request
            return;
        }
        self.sync_group_to(peer);
        if !self.is_contact(&peer) && self.state_of(&peer).is_none() {
            return; // a group member who is not a friend: no private chat is opened for them
        }
        self.push(&Key::Dm(peer), "", &format!("● {name} connected (fingerprint {})", fp(&peer)), true);
        match self.state_of(&peer) {
            Some(2) => self.send_req(peer),
            Some(0) => self.send_to(peer, &Peer::Accept),
            _ => {}
        }
        if self.is_contact(&peer) {
            if let Some(a) = self.my_addr.clone() {
                self.send_to(peer, &Peer::Addr(a));
            }
        }
        self.send_profile(peer);
        if self.is_contact(&peer) {
            self.send_presence(peer);
        }
        if let Some(q) = self.pending.remove(&peer) {
            for f in q {
                link.try_send(f);
            }
        }
    }

    async fn on_frame(&mut self, id: u64, data: Vec<u8>) {
        let Some(peer) = self.conns.get(&id).map(|c| c.peer) else {
            return;
        };
        if self.by_peer.get(&peer) != Some(&id) {
            return;
        }
        if self.is_com(&peer) {
            match dec::<ComFrame>(&data) {
                Ok(f) if f.0.len() <= COM_MAX => self.com_push(&peer, f.0),
                _ => {
                    self.conns.remove(&id);
                }
            }
            return;
        }
        if self.vault.servers.iter().any(|s| s.pk == hex(&peer)) {
            match dec::<S2C>(&data) {
                Ok(m) => self.on_server(peer, m).await,
                Err(_) => {
                    self.conns.remove(&id);
                }
            }
            return;
        }
        match dec::<Peer>(&data) {
            Ok(p) => self.on_peer(peer, p).await,
            Err(_) => {
                self.conns.remove(&id);
            }
        }
    }

    async fn on_peer(&mut self, peer: [u8; 32], p: Peer) {
        let me = self.ident.pk;
        let k = Key::Dm(peer);
        if self.is_blocked(&peer) {
            return;
        }
        if peer == me {
            self.on_sibling(p).await;
            return;
        }
        let pairing = self.pair_to.map_or(false, |(pk, _, _)| pk == peer)
            && matches!(p, Peer::Blob { kind: 1, .. } | Peer::Blob { kind: 3, .. } | Peer::PairNo);
        let open = matches!(p, Peer::Req { .. } | Peer::Accept | Peer::Profile(_) | Peer::Pair { .. }) || pairing;
        let grp = matches!(p, Peer::Sealed { .. } | Peer::GroupSync(_) | Peer::Kicked { .. });
        // group frames only from group members; everything private only from friends
        if !(open || (grp && self.trusted(&peer)) || self.is_contact(&peer)) {
            return;
        }
        match p {
            Peer::Req { prof, addr } => self.on_req(peer, prof, addr),
            Peer::Accept => self.on_accept(peer),
            Peer::Addr(a) => {
                let h = hex(&peer);
                if a.len() < 200 && a.contains(':') && !a.contains(char::is_whitespace) {
                    if let Some(c) = self.vault.contacts.iter_mut().find(|c| c.pk == h && c.state == 0) {
                        if c.addr.as_deref() != Some(a.as_str()) {
                            c.addr = Some(a);
                            self.save();
                        }
                    }
                }
            }
            Peer::Text(t) => self.handle(k, peer, Kind::Text(t), now()).await,
            Peer::Offer(o) => self.handle(k, peer, Kind::Offer(o), now()).await,
            Peer::Get { fid } => self.handle(k, peer, Kind::Get { fid, to: me }, now()).await,
            Peer::Chunk(c) => self.handle(k, peer, Kind::Chunk(c), now()).await,
            Peer::Profile(p) => self.on_profile(peer, p),
            Peer::PGet { hash } => self.on_pget(peer, hash),
            Peer::PData { hash, idx, last, data } => self.on_pdata(peer, hash, idx, last, data),
            Peer::GroupSync(st) => self.on_group_sync(peer, st),
            Peer::Kicked { gid, ban } => self.on_kicked(peer, gid, ban),
            Peer::Presence(p) => self.on_presence(peer, p),
            Peer::Pair { secret, dev, name, addr } => self.on_pair(peer, secret, dev, name, addr),
            Peer::PairNo => {
                self.pair_to = None;
                self.pair_state = "failed: the code was wrong, used or expired".into();
            }
            Peer::Blob { kind, idx, last, data } if pairing => {
                if let Some(d) = self.rx_blob(kind, idx, last, data) {
                    self.on_pair_blob(peer, kind, d);
                }
            }
            Peer::Blob { .. } | Peer::DevHello { .. } | Peer::TakeOver => {}
            Peer::Unfriend => {
                if self.is_contact(&peer) {
                    let n = self.name_of(&peer);
                    self.remove_friend(&peer);
                    self.sys(&format!("{n} removed you as a friend"));
                }
            }
            Peer::Invite(g) => {
                if self.is_ignored(&peer) || !self.vault.contacts.iter().any(|c| c.pk == hex(&peer)) {
                    return;
                }
                self.invites.push((peer, g.clone(), false));
                let n = self.invites.len();
                let who = self.name_of(&peer);
                let msg = format!("✉ {who} invites you to group “{}” — /gjoin {n}", clean(&g.name));
                self.push(&k, "", &msg, true);
            }
            Peer::Sealed { gid, blob } => {
                let Some(g) = self.group(&gid) else { return };
                if !g.members.iter().any(|m| m.pk == hex(&peer)) || g.banned.contains(&hex(&peer)) {
                    return;
                }
                if self.dup(&blob) {
                    return;
                }
                let Ok(key) = unhex32(&g.key) else { return };
                let Ok(inner) = open_sealed(&key, &aad_for_group(&gid), &blob) else {
                    return;
                };
                // star host: relay to everyone else (blobs stay encrypted end to end)
                if g.star_host.as_deref() == Some(hex(&me).as_str()) {
                    if let Ok(f) = enc(&Peer::Sealed { gid, blob }) {
                        for m in &g.members {
                            let Ok(p) = unhex32(&m.pk) else { continue };
                            if p == me || p == peer {
                                continue;
                            }
                            if let Some(id) = self.by_peer.get(&p) {
                                self.conns[id].link.try_send(f.clone());
                            }
                        }
                    }
                }
                self.handle(Key::Group(gid), inner.from, inner.kind, inner.ts).await;
            }
        }
    }

    async fn on_server(&mut self, spk: [u8; 32], m: S2C) {
        let Some(srv) = self.vault.servers.iter().find(|s| s.pk == hex(&spk)).cloned() else {
            return;
        };
        match m {
            S2C::Joined(c) => {
                let k = Key::Chan(srv.name.clone(), clean(&c));
                self.push(&k, "", "joined channel (end-to-end encrypted, the server only sees ciphertext)", true);
            }
            S2C::Err(e) => self.sys(&format!("server {}: {}", srv.name, clean(&e))),
            S2C::Deliver { chan, blob } => {
                let Some(rec) = self.vault.chans.iter().find(|c| c.server == srv.name && c.name == chan).cloned()
                else {
                    return;
                };
                if self.dup(&blob) {
                    return;
                }
                let Ok(key) = unhex32(&rec.key) else { return };
                let Ok(inner) = open_sealed(&key, &aad_for_chan(&spk, &chan), &blob) else {
                    return; // wrong passcode or tampered: silently ignored
                };
                self.handle(Key::Chan(srv.name, chan), inner.from, inner.kind, inner.ts).await;
            }
        }
    }

    /// One place that understands decrypted, authenticated content.
    async fn handle(&mut self, key: Key, from: [u8; 32], kind: Kind, ts: u64) {
        let who = self.name_of(&from);
        if matches!(kind, Kind::Text(_) | Kind::Offer(_)) {
            if self.is_blocked(&from) || self.is_ignored(&from) {
                return;
            }
            // timed-out group members cannot speak (the owner cannot be timed out)
            if let Key::Group(gid) = &key {
                if let Some(g) = self.group(gid) {
                    if g.owner != hex(&from) && self.mute_until(&g, &hex(&from)) > 0 {
                        return;
                    }
                }
            }
        }
        match kind {
            Kind::Text(t) => {
                if t.chars().count() <= MAX_TEXT {
                    if let Some((h, _)) = split_head(&t) {
                        if h.get("c").is_some() {
                            self.on_ctl(&key, &from, &h);
                            return;
                        }
                    }
                    self.hint_by = hex(&from);
                    self.push_at(&key, ts, &who, &t);
                    self.hint_by.clear();
                }
            }
            Kind::Offer(o) => {
                if from == self.ident.pk || o.size > MAX_FILE {
                    return;
                }
                let nm = safe_name(&o.name);
                let line_size = human(o.size);
                let viewable = self.view_kind_of(&nm, o.size).is_some();
                self.incoming.push(In { from, key: key.clone(), offer: o, st: InSt::Offered });
                let n = self.incoming.len();
                // pictures, videos and audio from friends open by themselves (can be turned off)
                let auto = viewable && !self.vault.no_auto_media && (matches!(key, Key::Group(_)) || self.is_contact(&from));
                if !(auto && self.cmd_get_q(n, true).await.is_ok()) {
                    self.push(&key, "", &format!("📎 {who} offers “{nm}” ({line_size}) — /get {n}"), true);
                }
            }
            Kind::Get { fid, to } => {
                if to == self.ident.pk && from != self.ident.pk {
                    self.start_stream(&key, fid, &who, from);
                }
            }
            Kind::Chunk(c) => self.on_chunk(&key, from, c),
            Kind::Member { pk, addr } => {
                let Key::Group(gid) = &key else { return };
                let h = hex(gid);
                if let Some(g) = self.vault.groups.iter_mut().find(|g| g.gid == h) {
                    if !g.members.iter().any(|m| m.pk == hex(&pk)) && !g.banned.contains(&hex(&pk)) {
                        g.members.push(Member { pk: hex(&pk), addr: addr.filter(|a| a.len() < 200) });
                        self.save();
                        let n = self.name_of(&pk);
                        self.push(&key, "", &format!("+ {n} joined the group"), true);
                    }
                }
            }
            Kind::Leave => {
                let Key::Group(gid) = &key else { return };
                let (h, fh) = (hex(gid), hex(&from));
                let mut left = false;
                if let Some(g) = self.vault.groups.iter_mut().find(|g| g.gid == h) {
                    if g.owner == fh {
                        return; // the owner hands the group over before leaving
                    }
                    let n = g.members.len();
                    g.members.retain(|m| m.pk != fh);
                    g.admins.retain(|a| *a != fh);
                    g.muted.retain(|(p, _)| *p != fh);
                    left = g.members.len() != n;
                }
                if left {
                    self.save();
                    self.push(&key, "", &format!("{who} left the group"), true);
                }
            }
        }
    }

    // ------------------------------------------------------------ history

    fn ttl_of(&self, k: &Option<Key>) -> u32 {
        k.as_ref().and_then(|k| self.vault.ttl.get(&key_str(k)).copied()).unwrap_or(0)
    }

    /// Delete messages older than each chat's timer.
    fn prune(&mut self) -> bool {
        let t = now();
        let mut changed = false;
        for i in 0..self.convos.len() {
            let ttl = self.ttl_of(&self.convos[i].key);
            if ttl == 0 {
                continue;
            }
            let cut = t.saturating_sub(ttl as u64);
            let (dl, sent) = (self.dir.join("downloads"), self.dir.join("sent"));
            let c = &mut self.convos[i];
            let n = c.lines.len();
            for m in c.lines.iter().filter(|m| m.ts < cut) {
                // expired pictures and clips go too, but only copies Hush made itself
                if let Some(f) = &m.file {
                    let p = std::path::Path::new(&f.path);
                    if p.starts_with(&dl) || p.starts_with(&sent) {
                        let _ = std::fs::remove_file(p);
                    }
                }
            }
            c.lines.retain(|m| m.ts >= cut);
            changed |= c.lines.len() != n;
        }
        if changed {
            self.dirty = true;
        }
        changed
    }

    fn load_history(&mut self) {
        let Ok(raw) = std::fs::read(self.store.aux_path("history.bin")) else { return };
        let Some(blob) = raw.strip_prefix(b"HHS1") else { return };
        let Ok(pt) = self.store.open_aux("history", blob) else { return };
        let Ok(map) = serde_json::from_slice::<HashMap<String, Vec<Msg>>>(&pt) else { return };
        for (k, lines) in map {
            let Some(key) = parse_key(&k) else { continue };
            if let Some(i) = self.convos.iter().position(|c| c.key.as_ref() == Some(&key)) {
                self.convos[i].lines = lines;
            }
        }
        self.prune();
    }

    /// Write chat history (encrypted) if anything changed. Returns true if messages were pruned.
    pub fn flush(&mut self) -> bool {
        if self.paired {
            return false;
        }
        let pruned = self.prune();
        if !self.dirty {
            return pruned;
        }
        let mut map: HashMap<String, &[Msg]> = HashMap::new();
        for c in &self.convos {
            if let Some(k) = &c.key {
                let n = c.lines.len();
                map.insert(key_str(k), &c.lines[n.saturating_sub(500)..]);
            }
        }
        let res = serde_json::to_vec(&map)
            .map_err(anyhow::Error::from)
            .and_then(|pt| self.store.seal_aux("history", &pt))
            .and_then(|blob| {
                let mut out = b"HHS1".to_vec();
                out.extend(blob);
                write_private(&self.store.aux_path("history.bin"), &out)
            });
        self.dirty = false;
        if let Err(e) = res {
            self.sys(&format!("could not save history: {e}"));
        }
        pruned
    }

    // ------------------------------------------------------------ profiles

    /// A full friend (request accepted).
    fn is_contact(&self, pk: &[u8; 32]) -> bool {
        self.state_of(pk) == Some(0)
    }

    fn state_of(&self, pk: &[u8; 32]) -> Option<u8> {
        let h = hex(pk);
        self.vault.contacts.iter().find(|c| c.pk == h).map(|c| c.state)
    }

    /// Friends, group members and servers: everybody else is a stranger.
    fn is_listed(&self, pk: &[u8; 32]) -> bool {
        let h = hex(pk);
        self.state_of(pk).is_some()
            || self.vault.servers.iter().any(|s| s.pk == h)
            || self.vault.coms.iter().any(|s| s.pk == h)
            || self.vault.groups.iter().any(|g| g.members.iter().any(|m| m.pk == h))
    }

    fn trusted(&self, pk: &[u8; 32]) -> bool {
        let h = hex(pk);
        self.is_contact(pk)
            || self.vault.servers.iter().any(|s| s.pk == h)
            || self.vault.groups.iter().any(|g| g.members.iter().any(|m| m.pk == h))
    }

    fn send_to(&self, peer: [u8; 32], p: &Peer) {
        if let (Some(c), Ok(f)) = (self.by_peer.get(&peer).and_then(|id| self.conns.get(id)), enc(p)) {
            c.link.try_send(f);
        }
    }

    fn send_req(&self, peer: [u8; 32]) {
        let mut prof = self.vault.profile.clone();
        prof.strip_media();
        self.send_to(peer, &Peer::Req { prof, addr: self.my_addr.clone() });
    }

    fn requests_json(&self) -> serde_json::Value {
        let v: Vec<serde_json::Value> = self
            .vault
            .requests
            .iter()
            .enumerate()
            .map(|(i, r)| {
                serde_json::json!({"n": i + 1, "pk": r.pk, "fp": unhex32(&r.pk).map(|p| fp(&p)).unwrap_or_default(), "profile": self.pjson(Some(&r.prof))})
            })
            .collect();
        serde_json::Value::Array(v)
    }

    fn on_req(&mut self, peer: [u8; 32], mut prof: Profile, addr: Option<String>) {
        let h = hex(&peer);
        match self.vault.contacts.iter().position(|c| c.pk == h) {
            Some(i) if self.vault.contacts[i].state == 0 => {
                self.send_to(peer, &Peer::Accept);
                return;
            }
            Some(i) => {
                // we had saved or asked them too: that settles it
                self.vault.contacts[i].state = 0;
                self.adopt_name(&h);
                self.save();
                self.send_to(peer, &Peer::Accept);
                self.send_profile(peer);
                let n = self.name_of(&peer);
                self.sys(&format!("{n} is now your friend"));
                return;
            }
            None => {}
        }
        prof.sanitize();
        prof.strip_media();
        let addr = addr.filter(|a| a.len() < 200 && a.contains(':'));
        self.vault.requests.retain(|r| r.pk != h);
        if self.vault.requests.len() >= 30 {
            return;
        }
        let who = if prof.name.is_empty() { fp(&peer) } else { prof.name.clone() };
        self.vault.requests.push(ReqRec { pk: h, addr, prof });
        self.save();
        self.sys(&format!("friend request from {who}"));
    }

    fn on_accept(&mut self, peer: [u8; 32]) {
        let h = hex(&peer);
        let Some(c) = self.vault.contacts.iter_mut().find(|c| c.pk == h && c.state == 2) else { return };
        c.state = 0;
        self.adopt_name(&h);
        self.save();
        self.send_profile(peer);
        let n = self.name_of(&peer);
        self.sys(&format!("{n} accepted your friend request"));
    }

    fn media_path(&self, h: &[u8; 32]) -> PathBuf {
        self.dir.join("media").join(format!("{}.enc", hex(h)))
    }

    fn write_media(&self, h: &[u8; 32], d: &[u8]) -> Result<()> {
        std::fs::create_dir_all(self.dir.join("media"))?;
        let blob = self.store.seal_aux(&format!("media:{}", hex(h)), d)?;
        write_private(&self.media_path(h), &blob)
    }

    fn read_media(&self, h: &[u8; 32]) -> Option<Vec<u8>> {
        let raw = std::fs::read(self.media_path(h)).ok()?;
        self.store.open_aux(&format!("media:{}", hex(h)), &raw).ok()
    }

    fn all_refs(&self) -> Vec<[u8; 32]> {
        let mut v = vec![];
        for p in std::iter::once(&self.vault.profile).chain(self.vault.profiles.values()) {
            for m in p.refs().into_iter().flatten() {
                v.push(m.hash);
            }
        }
        for g in &self.vault.groups {
            if let Some(r) = &g.pic {
                v.push(r.hash);
            }
        }
        v
    }

    /// Decrypted media as base64, only for files that belong to a known profile.
    pub fn media_b64(&self, hh: &str) -> Option<String> {
        let h = unhex32(hh).ok()?;
        if !self.all_refs().contains(&h) {
            return None;
        }
        self.read_media(&h).map(|d| media::b64(&d))
    }

    /// Delete media no profile refers to any more.
    fn gc_media(&self) {
        let keep: HashSet<String> = self.all_refs().iter().map(|h| format!("{}.enc", hex(h))).collect();
        if let Ok(rd) = std::fs::read_dir(self.dir.join("media")) {
            for e in rd.flatten() {
                if !keep.contains(&e.file_name().to_string_lossy().to_string()) {
                    let _ = std::fs::remove_file(e.path());
                }
            }
        }
    }

    fn pjson(&self, p: Option<&Profile>) -> serde_json::Value {
        use serde_json::json;
        let Some(p) = p else { return serde_json::Value::Null };
        let h = |m: &Option<MediaRef>| m.as_ref().filter(|r| self.media_path(&r.hash).exists()).map(|r| hex(&r.hash));
        json!({"name":p.name,"bio":p.bio,"color":p.color,"font":p.font,"fx":p.fx,"av":h(&p.av),"bn":h(&p.bn),"ef":h(&p.ef),"wp":h(&p.wp),"deco":p.deco,"c2":p.c2,"ptheme":p.ptheme,"card":p.card})
    }

    /// Friends get everything; anyone else only the text part (so a stranger can preview you).
    fn send_profile(&self, peer: [u8; 32]) {
        let mut p = self.vault.profile.clone();
        if !self.is_contact(&peer) {
            p.strip_media();
        }
        self.send_to(peer, &Peer::Profile(p));
    }

    fn broadcast_profile(&self) {
        let pks: Vec<[u8; 32]> = self.by_peer.keys().copied().collect();
        for p in pks {
            self.send_profile(p);
        }
    }

    fn on_profile(&mut self, peer: [u8; 32], mut p: Profile) {
        let Some(st) = self.state_of(&peer) else { return };
        p.sanitize();
        if st != 0 {
            p.strip_media();
        }
        let k = hex(&peer);
        if self.vault.profiles.get(&k) != Some(&p) {
            self.vault.profiles.insert(k.clone(), p.clone());
            self.adopt_name(&k);
            self.save();
            self.gc_media();
        }
        let slots = [
            (&p.av, media::MAX_AVATAR, false),
            (&p.bn, media::MAX_BANNER, false),
            (&p.ef, media::MAX_EFFECT, true),
            (&p.wp, media::MAX_WALLPAPER, false),
        ];
        let mut asks = vec![];
        for (m, cap, video) in slots {
            let Some(r) = m else { continue };
            if self.media_path(&r.hash).exists() || self.want.contains_key(&r.hash) || self.want.len() >= 6 {
                continue;
            }
            self.want.insert(r.hash, Dl { from: peer, size: r.size as usize, cap, video, next: 0, buf: Vec::new() });
            asks.push(r.hash);
        }
        if let Some(c) = self.by_peer.get(&peer).and_then(|id| self.conns.get(id)) {
            for h in asks {
                if let Ok(f) = enc(&Peer::PGet { hash: h }) {
                    c.link.try_send(f);
                }
            }
        }
    }

    fn on_pget(&mut self, peer: [u8; 32], hash: [u8; 32]) {
        let mine = self.is_contact(&peer) && self.vault.profile.refs().iter().any(|m| matches!(m, Some(r) if r.hash == hash));
        let ph = hex(&peer);
        let gpic = self.vault.groups.iter().any(|g| {
            g.pic.as_ref().map_or(false, |r| r.hash == hash) && g.members.iter().any(|m| m.pk == ph) && !g.banned.contains(&ph)
        });
        if !(mine || gpic) {
            return;
        }
        let Some(link) = self.by_peer.get(&peer).and_then(|id| self.conns.get(id)).map(|c| c.link.clone()) else { return };
        if self.serving.len() >= 6 || !self.serving.insert((peer, hash)) {
            return;
        }
        let data = self.read_media(&hash);
        let tx = self.loc.clone();
        tokio::spawn(async move {
            if let Some(d) = data {
                let total = d.len();
                for (i, ch) in d.chunks(CHUNK).enumerate() {
                    let last = (i + 1) * CHUNK >= total;
                    let Ok(f) = enc(&Peer::PData { hash, idx: i as u32, last, data: ch.to_vec() }) else { break };
                    if link.send(f).await.is_err() {
                        break;
                    }
                }
            }
            let _ = tx.send(Local::Served((peer, hash)));
        });
    }

    fn on_pdata(&mut self, peer: [u8; 32], hash: [u8; 32], idx: u32, last: bool, data: Vec<u8>) {
        let Some(d) = self.want.get_mut(&hash) else { return };
        if d.from != peer || idx != d.next || data.len() > CHUNK || d.buf.len() + data.len() > d.size {
            self.want.remove(&hash);
            return;
        }
        d.buf.extend_from_slice(&data);
        d.next += 1;
        if !last {
            return;
        }
        let Some(d) = self.want.remove(&hash) else { return };
        let ok = d.buf.len() == d.size
            && Blake2s256::digest(&d.buf).as_slice() == &hash[..]
            && media::check(&d.buf, d.video, d.cap).is_ok();
        if ok {
            if let Err(e) = self.write_media(&hash, &d.buf) {
                self.sys(&format!("could not save profile media: {e}"));
            }
        }
    }

    // ------------------------------------------------------------ files (EFSSS)

    fn start_stream(&mut self, key: &Key, fid: [u8; 16], who: &str, to: [u8; 32]) {
        let Some(o) = self.outgoing.get(&fid) else { return };
        if &o.key != key || self.streaming.get(&fid).copied().unwrap_or(0) >= 6 {
            return;
        }
        let Ok(mut out) = self.out_for(key) else { return };
        // in a mesh group only the member who asked needs the data
        if let Key::Group(gid) = key {
            if self.group(gid).map_or(false, |g| g.star_host.is_none()) {
                if let Some(id) = self.by_peer.get(&to) {
                    out.links = vec![self.conns[id].link.clone()];
                }
            }
        }
        let path = o.path.clone();
        *self.streaming.entry(fid).or_insert(0) += 1;
        self.push(key, "", &format!("↑ sending to {who}…"), true);
        let tx = self.loc.clone();
        tokio::spawn(async move {
            let err = stream_file(path, fid, out).await.err().map(|e| e.to_string());
            let _ = tx.send(Local::Sent { fid, err });
        });
    }

    fn on_chunk(&mut self, key: &Key, from: [u8; 32], c: Chunk) {
        let Some(i) = self.incoming.iter().position(|x| x.offer.fid == c.fid && x.from == from && &x.key == key) else {
            return;
        };
        let mut done: Option<std::result::Result<(), String>> = None;
        let mut pct = 0;
        {
            let f = &mut self.incoming[i];
            let size = f.offer.size;
            if let InSt::Recv { f: file, next, got, h, .. } = &mut f.st {
                if c.idx < *next {
                    return; // duplicate from a repeated request
                }
                if c.idx > *next {
                    return; // a part of someone else's copy of the same file: wait for ours
                }
                if *got + c.data.len() as u64 > size || c.data.len() > CHUNK {
                    done = Some(Err("out-of-order or oversized data".into()));
                } else if let Err(e) = file.write_all(&c.data) {
                    done = Some(Err(e.to_string()));
                } else {
                    h.update(&c.data);
                    *got += c.data.len() as u64;
                    *next += 1;
                    pct = if size == 0 { 100 } else { (*got * 100 / size) as u32 };
                    if c.last {
                        let ok = *got == size && h.clone().finalize().as_slice() == f.offer.hash;
                        done = Some(if ok { Ok(()) } else { Err("hash mismatch — file discarded".into()) });
                    }
                }
            } else {
                return;
            }
        }
        let name = safe_name(&self.incoming[i].offer.name);
        match done {
            None => self.status = format!("↓ {name} {pct}%"),
            Some(r) => {
                self.status.clear();
                let st = std::mem::replace(&mut self.incoming[i].st, InSt::Failed);
                let InSt::Recv { f, tmp, .. } = st else { return };
                drop(f);
                match r {
                    Ok(()) => {
                        let dest = unique(&self.dir.join("downloads"), &name);
                        match std::fs::rename(&tmp, &dest) {
                            Ok(()) => {
                                self.incoming[i].st = InSt::Done;
                                let size = self.incoming[i].offer.size;
                                let from = self.incoming[i].from;
                                let kind = media::view_kind(&name).filter(|k| media::view_ok(k, &read_head(&dest)));
                                match kind {
                                    Some(k) => {
                                        let who = self.name_of(&from);
                                        let f = FileRef { path: dest.display().to_string(), name: name.clone(), kind: k.into(), size };
                                        self.put_file(key, now(), &who, f);
                                    }
                                    None => self.push(key, "", &format!("✔ saved {}", dest.display()), true),
                                }
                            }
                            Err(e) => self.push(key, "", &format!("✖ could not save: {e}"), true),
                        }
                    }
                    Err(e) => {
                        let _ = std::fs::remove_file(&tmp);
                        self.push(key, "", &format!("✖ transfer of {name} failed: {e}"), true);
                    }
                }
            }
        }
    }

    async fn cmd_get(&mut self, n: usize) -> Result<()> {
        self.cmd_get_q(n, false).await
    }

    async fn cmd_get_q(&mut self, n: usize, quiet: bool) -> Result<()> {
        let f = self.incoming.get_mut(n.wrapping_sub(1)).ok_or_else(|| anyhow!("no such file"))?;
        if !matches!(f.st, InSt::Offered | InSt::Failed) {
            bail!("already handled");
        }
        let dir = self.dir.join("downloads");
        std::fs::create_dir_all(&dir)?;
        let tmp = dir.join(format!(".{}.part", hex(&f.offer.fid[..6])));
        let file = std::fs::File::create(&tmp)?;
        f.st = InSt::Recv { f: file, tmp, next: 0, got: 0, h: Blake2s256::new() };
        let (key, from, fid) = (f.key.clone(), f.from, f.offer.fid);
        let out = self.out_for(&key)?;
        out.emit(Kind::Get { fid, to: from }, false, false).await?;
        if !quiet {
            self.note("requested — receiving…");
        }
        Ok(())
    }

    // ------------------------------------------------------------ local events

    pub async fn on_local(&mut self, l: Local) {
        match l {
            Local::Err(e) => self.note(&format!("error: {e}")),
            Local::Tor(Ok((socks, onion))) => {
                self.tor_state = "ready".into();
                self.net.socks.store(socks, std::sync::atomic::Ordering::Relaxed);
                if onion.is_empty() {
                    self.sys("tor ready (outbound only — turn on onion hosting in Settings to receive connections)");
                } else {
                    self.sys(&format!("tor ready — your onion address: {onion}"));
                    if self.my_addr.is_none() {
                        self.my_addr = Some(onion);
                    }
                    if let Some(a) = self.my_addr.clone() {
                        let friends: Vec<[u8; 32]> = self.by_peer.keys().copied().filter(|p| self.is_contact(p)).collect();
                        for p in friends {
                            self.send_to(p, &Peer::Addr(a.clone()));
                        }
                    }
                }
            }
            Local::Tor(Err(e)) => {
                self.tor_state = format!("failed: {}", clean(&e));
                self.sys(&format!("Tor could not start: {e}"));
            }
            Local::Lan { pk, addr } => {
                if self.vault.contacts.iter().any(|c| c.pk == hex(&pk)) && !self.by_peer.contains_key(&pk) {
                    let n = self.name_of(&pk);
                    self.sys(&format!("found {n} on your LAN"));
                    self.dial(pk, addr);
                }
            }
            Local::Synced => self.sync_busy = 0,
            Local::Served(k) => {
                self.serving.remove(&k);
            }
            Local::ProfMedia { slot, res } => match res {
                Err(e) => {
                    self.media_err = e.clone();
                    self.note(&format!("error: {e}"));
                }
                Ok(data) => {
                    self.media_err.clear();
                    let hash: [u8; 32] = Blake2s256::digest(&data).into();
                    let r = MediaRef { hash, size: data.len() as u32 };
                    if let Err(e) = self.write_media(&hash, &data) {
                        self.note(&format!("error: {e}"));
                        return;
                    }
                    if let Some(gh) = slot.strip_prefix("gp:") {
                        if let Some(gid) = unhex(gh).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()) {
                            let me = hex(&self.ident.pk);
                            if self.vault.groups.iter().any(|g| g.gid == gh && g.is_admin(&me)) {
                                self.edit_group(gid, vec![], |g| g.pic = Some(r));
                                self.gc_media();
                            }
                        }
                        return;
                    }
                    let p = &mut self.vault.profile;
                    match slot.as_str() {
                        "av" => p.av = Some(r),
                        "bn" => p.bn = Some(r),
                        "ef" => p.ef = Some(r),
                        "wp" => p.wp = Some(r),
                        _ => return,
                    }
                    self.save();
                    self.gc_media();
                    self.broadcast_profile();
                }
            },
            Local::Sent { fid, err } => {
                if let Some(n) = self.streaming.get_mut(&fid) {
                    *n = n.saturating_sub(1);
                    if *n == 0 {
                        self.streaming.remove(&fid);
                    }
                }
                if let Some(o) = self.outgoing.get(&fid) {
                    let k = o.key.clone();
                    match err {
                        None => self.push(&k, "", "✔ file sent", true),
                        Some(e) => self.push(&k, "", &format!("✖ send failed: {e}"), true),
                    }
                }
            }
            Local::Offer { key, path, name, size, hash } => {
                let fid: [u8; 16] = rand_bytes();
                let offer = Offer { fid, name: name.clone(), size, hash };
                match self.out_for(&key) {
                    Ok(out) => match out.emit(Kind::Offer(offer), true, false).await {
                        Ok(n) => {
                            self.mark(n);
                            self.outgoing.insert(fid, OutFile { path: path.clone(), key: key.clone() });
                            match self.view_kind_of(&name, size) {
                                Some(k) => {
                                    let f = FileRef { path: path.display().to_string(), name: name.clone(), kind: k.into(), size };
                                    self.put_file(&key, now(), "you", f);
                                }
                                None => {
                                    let m = format!("📎 offered “{name}” ({}) — waiting for them to accept it", human(size));
                                    self.push(&key, "", &m, true);
                                }
                            }
                        }
                        Err(e) => self.note(&format!("error: {e}")),
                    },
                    Err(e) => self.note(&format!("error: {e}")),
                }
            }
            Local::ChanKey { server, chan, key, pass, fresh } => {
                if !self.vault.chans.iter().any(|c| c.server == server && c.name == chan) {
                    self.vault.chans.push(ChanRec {
                        server: server.clone(),
                        name: chan.clone(),
                        key: hex(&key),
                        pass: pass.clone(),
                    });
                    self.save();
                }
                let k = Key::Chan(server.clone(), chan.clone());
                let i = self.idx_of(&k);
                self.cur = i;
                self.convos[i].unread = 0;
                if fresh {
                    self.put(i, "", &format!("new channel passcode: {pass}  — share it with members over a safe route"), true);
                }
                self.connect_server(&server);
                if let Some(s) = self.vault.servers.iter().find(|s| s.name == server).and_then(|s| unhex32(&s.pk).ok()) {
                    if let Some(id) = self.by_peer.get(&s) {
                        if let Ok(b) = enc(&C2S::Join(chan)) {
                            self.conns[id].link.try_send(b);
                        }
                    }
                }
            }
        }
    }

    fn connect_server(&mut self, name: &str) {
        if let Some(s) = self.vault.servers.iter().find(|s| s.name == name).cloned() {
            if let Ok(pk) = unhex32(&s.pk) {
                self.dial(pk, s.addr);
            }
        }
    }

    pub async fn on_tick(&mut self) {
        if self.paired {
            return;
        }
        self.tick_devices();
        if !self.active() {
            return; // standby: no contact, group or server links
        }
        // reconnect: servers with joined channels, group peers with known addresses
        let servers: Vec<String> = self.vault.chans.iter().map(|c| c.server.clone()).collect::<HashSet<_>>().into_iter().collect();
        for s in servers {
            self.connect_server(&s);
        }
        let mut todo = vec![];
        for c in &self.vault.coms {
            if let (Ok(p), a) = (unhex32(&c.pk), c.addr.clone()) {
                todo.push((p, a));
            }
        }
        for g in &self.vault.groups {
            let host = g.star_host.as_deref().and_then(|h| unhex32(h).ok());
            for m in &g.members {
                let (Ok(p), Some(a)) = (unhex32(&m.pk), m.addr.clone()) else { continue };
                if p == self.ident.pk || host.map(|h| h != self.ident.pk && h != p).unwrap_or(false) {
                    continue;
                }
                todo.push((p, a));
            }
        }
        for c in &self.vault.contacts {
            if let (Ok(p), Some(a)) = (unhex32(&c.pk), c.addr.clone()) {
                todo.push((p, a));
            }
        }
        for (p, a) in todo {
            self.dial(p, a);
        }
    }

    async fn send_text(&mut self, text: String) {
        if !self.active() {
            self.note("This device is in standby. Messages arrive on your main device; tap “Make this device main” in Settings → Devices to chat here.");
            return;
        }
        let text: String = text.chars().take(MAX_TEXT).collect();
        let Some(key) = self.convos[self.cur].key.clone() else {
            self.note("Open a chat first.");
            return;
        };
        if let Key::Group(gid) = &key {
            let until = self.group(gid).map_or(0, |g| self.mute_until(&g, &hex(&self.ident.pk)));
            if until > 0 {
                self.note("You are timed out in this group for now.");
                return;
            }
        }
        match self.out_for(&key) {
            Ok(out) => match out.emit(Kind::Text(text.clone()), true, false).await {
                Ok(n) => {
                    self.mark(n);
                    self.push(&key, "you", &text, false);
                }
                Err(e) => self.note(&format!("error: {e}")),
            },
            Err(e) => {
                if let Key::Dm(pk) = &key {
                    // not connected yet: dial and queue
                    if let (Some(addr), Ok(f)) = (self.addr_of(pk), enc(&Peer::Text(text.clone()))) {
                        self.pending.entry(*pk).or_default().push(f);
                        self.dial(*pk, addr);
                        self.push(&key, "you", &format!("{text}  (queued)"), false);
                        return;
                    }
                }
                if e.to_string() == "not connected" {
                    self.note("Not connected yet. Hush keeps trying while both of you are online with Tor ready.");
                } else {
                    self.note(&format!("error: {e}"));
                }
            }
        }
    }

    fn addr_of(&self, pk: &[u8; 32]) -> Option<String> {
        let h = hex(pk);
        self.vault.contacts.iter().find(|c| c.pk == h).and_then(|c| c.addr.clone())
    }

    // ------------------------------------------------------------ commands

    async fn command(&mut self, line: &str) -> Result<()> {
        let a: Vec<&str> = line[1..].split_whitespace().collect();
        let Some(cmd) = a.first() else { return Ok(()) };
        match *cmd {
            "me" => {
                let addr = self.my_addr.clone().unwrap_or_else(|| "<your-address>:PORT".into());
                self.note(&format!("ID: {}", hex(&self.ident.pk)));
                self.note(&format!("fingerprint: {}", fp(&self.ident.pk)));
                self.note(&format!("share this invite: {}@{}", hex(&self.ident.pk), addr));
                if let Some(p) = self.listening {
                    self.note(&format!("listening on port {p}"));
                }
            }
            "tz" => {
                self.vault.tz = a.get(1).ok_or_else(|| anyhow!("usage: /tz <minutes>"))?.parse()?;
                self.save();
            }
            "contacts" => {
                let l: Vec<String> = self
                    .vault
                    .contacts
                    .iter()
                    .map(|c| format!("{} — {}{}", c.name, unhex32(&c.pk).map(|p| fp(&p)).unwrap_or_default(), c.addr.as_ref().map(|x| format!(" @ {x}")).unwrap_or_default()))
                    .collect();
                for x in l {
                    self.note(&x);
                }
            }
            "add" => {
                let (name, inv) = (a.get(1), a.get(2));
                let (Some(name), Some(inv)) = (name, inv) else { bail!("usage: /add <name> <id[@host:port]>") };
                if !valid_name(name) {
                    bail!("names: letters, digits, - and _ (max 24)");
                }
                let (pk, addr) = split_invite(inv)?;
                if pk == self.ident.pk {
                    bail!("that's you");
                }
                if self.is_blocked(&pk) {
                    bail!("you blocked this person: unblock them first");
                }
                if self.vault.contacts.iter().any(|c| c.name.eq_ignore_ascii_case(name) || c.pk == hex(&pk)) {
                    bail!("contact already exists");
                }
                let dial_to = addr.clone();
                self.vault.contacts.push(Contact { name: name.to_string(), pk: hex(&pk), addr, state: 1 });
                self.save();
                if let Some(ad) = dial_to {
                    self.dial(pk, ad);
                }
                self.note(&format!("added {name}. Verify this fingerprint with them over a trusted channel: {}", fp(&pk)));
                self.idx_of(&Key::Dm(pk));
            }
            "dm" => {
                let pk = self.contact_pk(a.get(1).ok_or_else(|| anyhow!("usage: /dm <name>"))?).ok_or_else(|| anyhow!("no such contact"))?;
                let i = self.idx_of(&Key::Dm(pk));
                self.cur = i;
                self.convos[i].unread = 0;
                match self.addr_of(&pk) {
                    Some(ad) => self.dial(pk, ad),
                    None => self.note("You do not have their address yet. Ask them for a fresh invite once their Tor address is ready, or wait for them to connect to you."),
                }
            }
            "group" => match a.get(1).copied() {
                Some("new") => {
                    let name = a.get(2).ok_or_else(|| anyhow!("usage: /group new <name> [star]"))?;
                    let star = a.get(3) == Some(&"star");
                    let gid: [u8; 16] = rand_bytes();
                    let key: [u8; 32] = rand_bytes();
                    self.vault.groups.push(GroupRec {
                        gid: hex(&gid),
                        name: clean(name).chars().take(32).collect(),
                        key: hex(&key),
                        star_host: star.then(|| hex(&self.ident.pk)),
                        members: vec![Member { pk: hex(&self.ident.pk), addr: self.my_addr.clone() }],
                        owner: hex(&self.ident.pk),
                        ..Default::default()
                    });
                    self.save();
                    let i = self.idx_of(&Key::Group(gid));
                    self.cur = i;
                    self.note(if star {
                        "star group created: you are the hub (members connect only to you; you still can't read content you don't hold the key for — everyone shares one key)"
                    } else {
                        "mesh group created: everyone links to everyone, no middleman"
                    });
                    self.note("Group created. Use the invite button to add friends.");
                }
                Some("invite") => {
                    let Some(Key::Group(gid)) = self.convos[self.cur].key.clone() else { bail!("open a group first") };
                    let name = a.get(2).ok_or_else(|| anyhow!("usage: /group invite <contact>"))?;
                    let pk = self.contact_pk(name).ok_or_else(|| anyhow!("no such contact"))?;
                    let g = self.group(&gid).ok_or_else(|| anyhow!("unknown group"))?;
                    if g.banned.contains(&hex(&pk)) {
                        bail!("they are banned from this group");
                    }
                    if !g.owner.is_empty() && !g.is_admin(&hex(&self.ident.pk)) {
                        bail!("only the owner or an admin can invite");
                    }
                    let caddr = self.addr_of(&pk);
                    let linkid = *self.by_peer.get(&pk).ok_or_else(|| anyhow!("connect to them first"))?;
                    // tell existing members first so they will accept the newcomer
                    if !g.members.iter().any(|m| m.pk == hex(&pk)) {
                        let out = self.out_for(&Key::Group(gid))?;
                        out.emit(Kind::Member { pk, addr: caddr.clone() }, false, false).await?;
                        if let Some(gr) = self.vault.groups.iter_mut().find(|x| x.gid == g.gid) {
                            gr.members.push(Member { pk: hex(&pk), addr: caddr });
                        }
                        self.save();
                    }
                    let g = self.group(&gid).ok_or_else(|| anyhow!("unknown group"))?;
                    let inv = GroupInv {
                        gid,
                        name: g.name.clone(),
                        key: unhex32(&g.key)?,
                        star_host: g.star_host.as_deref().and_then(|h| unhex32(h).ok()),
                        members: g.members.iter().filter_map(|m| unhex32(&m.pk).ok().map(|p| (p, m.addr.clone()))).collect(),
                        owner: unhex32(&g.owner).ok(),
                    };
                    self.conns[&linkid].link.try_send(enc(&Peer::Invite(inv))?);
                    self.note(&format!("invite sent to {name}"));
                }
                _ => bail!("usage: /group new <name> [star] | /group invite <contact>"),
            },
            "gjoin" => {
                let n: usize = a.get(1).ok_or_else(|| anyhow!("usage: /gjoin <n>"))?.parse()?;
                let (from, inv, used) = self.invites.get_mut(n.wrapping_sub(1)).ok_or_else(|| anyhow!("no such invite"))?;
                if *used {
                    bail!("already accepted");
                }
                *used = true;
                let (from, inv) = (*from, inv.clone());
                if self.group(&inv.gid).is_some() {
                    bail!("you are already in that group");
                }
                let mut members: Vec<Member> =
                    inv.members.iter().map(|(p, ad)| Member { pk: hex(p), addr: ad.clone() }).collect();
                if !members.iter().any(|m| m.pk == hex(&self.ident.pk)) {
                    members.push(Member { pk: hex(&self.ident.pk), addr: self.my_addr.clone() });
                }
                if !members.iter().any(|m| m.pk == hex(&from)) {
                    members.push(Member { pk: hex(&from), addr: None });
                }
                self.vault.groups.push(GroupRec {
                    gid: hex(&inv.gid),
                    name: clean(&inv.name).chars().take(32).collect(),
                    key: hex(&inv.key),
                    star_host: inv.star_host.map(|h| hex(&h)),
                    members,
                    owner: inv.owner.map(|o| hex(&o)).unwrap_or_default(),
                    ..Default::default()
                });
                self.save();
                let i = self.idx_of(&Key::Group(inv.gid));
                self.cur = i;
                self.convos[i].unread = 0;
                self.note("joined. connecting to members…");
                self.on_tick().await;
            }
            "server" => {
                if a.get(1) != Some(&"add") {
                    bail!("usage: /server add <name> <id@host:port>");
                }
                let (Some(name), Some(inv)) = (a.get(2), a.get(3)) else { bail!("usage: /server add <name> <id@host:port>") };
                let (pk, addr) = split_invite(inv)?;
                let addr = addr.ok_or_else(|| anyhow!("include @host:port"))?;
                if !valid_name(name) || self.vault.servers.iter().any(|s| s.name == *name) {
                    bail!("bad or duplicate server name");
                }
                self.vault.servers.push(Server { name: name.to_string(), pk: hex(&pk), addr });
                self.save();
                self.note(&format!("server {name} saved (fingerprint {}). Next, join a channel from the + menu.", fp(&pk)));
            }
            "join" => {
                let (Some(server), Some(chan)) = (a.get(1), a.get(2)) else { bail!("usage: /join <server> <channel> [passcode]") };
                let spk = self
                    .vault
                    .servers
                    .iter()
                    .find(|s| s.name == *server)
                    .and_then(|s| unhex32(&s.pk).ok())
                    .ok_or_else(|| anyhow!("unknown server"))?;
                let (server, chan) = (server.to_string(), chan.trim_start_matches('#').to_string());
                if self.vault.chans.iter().any(|c| c.server == server && c.name == chan) {
                    let k = Key::Chan(server.clone(), chan);
                    self.cur = self.idx_of(&k);
                    self.connect_server(&server);
                    return Ok(());
                }
                let (pass, fresh) = match a.get(3) {
                    Some(_) => (a[3..].join(""), false),
                    None => (kdf_pass(), true),
                };
                self.note("deriving channel key (heavy on purpose)…");
                let tx = self.loc.clone();
                let ch = chan.clone();
                tokio::task::spawn_blocking(move || {
                    let r = chan_key(&pass, &spk, &ch);
                    let _ = tx.send(match r {
                        Ok(k) => Local::ChanKey { server, chan: ch, key: *k, pass, fresh },
                        Err(e) => Local::Err(e.to_string()),
                    });
                });
            }
            "passcode" => {
                let Some(Key::Chan(s, c)) = self.convos[self.cur].key.clone() else { bail!("open a channel first") };
                let p = self.vault.chans.iter().find(|x| x.server == s && x.name == c).map(|x| x.pass.clone()).unwrap_or_default();
                self.note(&format!("passcode: {p}"));
            }
            "send" => {
                let path = line[1..].trim_start()[4..].trim().trim_matches('"').to_string();
                if path.is_empty() {
                    bail!("usage: /send <path>");
                }
                let key = self.convos[self.cur].key.clone().ok_or_else(|| anyhow!("open a chat first"))?;
                self.out_for(&key)?;
                let pb = PathBuf::from(&path);
                let md = std::fs::metadata(&pb)?;
                if !md.is_file() || md.len() > MAX_FILE {
                    bail!("not a regular file, or larger than 4 GiB");
                }
                let name = safe_name(&pb.file_name().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default());
                let tx = self.loc.clone();
                let sent_dir = self.dir.join("sent");
                let vk = self.view_kind_of(&name, md.len());
                self.note("preparing file…");
                tokio::task::spawn_blocking(move || {
                    let (mut pb, mut size) = (pb, md.len());
                    // pictures, videos and audio are copied (pictures also cleaned of location and camera
                    // details) so they stay viewable in the chat even if the original moves
                    if let Some(k) = vk {
                        let r = (|| -> std::result::Result<(PathBuf, u64), String> {
                            std::fs::create_dir_all(&sent_dir).map_err(|e| e.to_string())?;
                            let dest = unique(&sent_dir, &name);
                            if k == "image" {
                                let buf = std::fs::read(&pb).map_err(|e| e.to_string())?;
                                let clean = media::prepare_chat_image(buf).map_err(|e| format!("this picture could not be cleaned of private details ({e})"))?;
                                std::fs::write(&dest, &clean).map_err(|e| e.to_string())?;
                                Ok((dest, clean.len() as u64))
                            } else {
                                std::fs::copy(&pb, &dest).map_err(|e| e.to_string())?;
                                Ok((dest, size))
                            }
                        })();
                        match r {
                            Ok((d, s)) => {
                                pb = d;
                                size = s;
                            }
                            Err(e) => {
                                let _ = tx.send(Local::Err(e));
                                return;
                            }
                        }
                    }
                    let r = (|| -> Result<[u8; 32]> {
                        let mut f = std::fs::File::open(&pb)?;
                        let mut h = Blake2s256::new();
                        let mut b = vec![0u8; 1 << 16];
                        loop {
                            let n = std::io::Read::read(&mut f, &mut b)?;
                            if n == 0 {
                                break;
                            }
                            h.update(&b[..n]);
                        }
                        Ok(h.finalize().into())
                    })();
                    let _ = tx.send(match r {
                        Ok(hash) => Local::Offer { key, path: pb, name, size, hash },
                        Err(e) => Local::Err(e.to_string()),
                    });
                });
            }
            "torretry" => {
                if !self.tor_state.starts_with("failed") {
                    bail!("Tor is not in a failed state");
                }
                if let Some((d, port, host)) = self.tor_cfg.clone() {
                    self.tor_state = "starting".into();
                    tokio::spawn(tor_task(d, port, host, self.loc.clone()));
                }
            }
            "request" => {
                let name = a.get(1).ok_or_else(|| anyhow!("usage: /request <name>"))?;
                let pk = self.contact_pk(name).ok_or_else(|| anyhow!("no such contact"))?;
                let hx = hex(&pk);
                let c = self.vault.contacts.iter_mut().find(|c| c.pk == hx).ok_or_else(|| anyhow!("no such contact"))?;
                if c.state == 0 {
                    bail!("already friends");
                }
                c.state = 2;
                let addr = c.addr.clone();
                self.save();
                if self.by_peer.contains_key(&pk) {
                    self.send_req(pk);
                } else if let Some(ad) = addr {
                    self.dial(pk, ad); // the request goes out as soon as the link is up
                }
                self.note("friend request sent");
            }
            "accept" => {
                let n: usize = a.get(1).ok_or_else(|| anyhow!("usage: /accept <n> [name]"))?.parse()?;
                let r = self.vault.requests.get(n.wrapping_sub(1)).cloned().ok_or_else(|| anyhow!("no such request"))?;
                let pk = unhex32(&r.pk)?;
                let base = a.get(2).map(|s| s.to_string()).unwrap_or_else(|| r.prof.name.clone());
                let mut name: String = base.chars().filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-').take(20).collect();
                if name.is_empty() {
                    name = format!("f{}", &r.pk[..6]);
                }
                let mut uniq = name.clone();
                let mut i = 2;
                while self.vault.contacts.iter().any(|c| c.name.eq_ignore_ascii_case(&uniq)) {
                    uniq = format!("{name}{i}");
                    i += 1;
                }
                self.vault.requests.remove(n - 1);
                if let Some(c) = self.vault.contacts.iter_mut().find(|c| c.pk == r.pk) {
                    c.state = 0;
                    self.vault.profiles.insert(r.pk.clone(), r.prof.clone());
                    self.adopt_name(&r.pk);
                } else {
                    self.vault.contacts.push(Contact { name: uniq, pk: r.pk.clone(), addr: r.addr.clone(), state: 0 });
                }
                self.vault.profiles.insert(r.pk.clone(), r.prof.clone());
                self.save();
                let i = self.idx_of(&Key::Dm(pk));
                self.cur = i;
                if self.by_peer.contains_key(&pk) {
                    self.send_to(pk, &Peer::Accept);
                    self.send_profile(pk);
                } else if let Some(ad) = r.addr {
                    self.dial(pk, ad); // Accept and profile are sent when the link comes up
                }
            }
            "decline" => {
                let n: usize = a.get(1).ok_or_else(|| anyhow!("usage: /decline <n>"))?.parse()?;
                if n == 0 || n > self.vault.requests.len() {
                    bail!("no such request");
                }
                self.vault.requests.remove(n - 1);
                self.save();
            }
            "com_add" => {
                // /com_add <key>@<address> [name]
                let inv = a.get(1).ok_or_else(|| anyhow!("usage: /com_add <key>@<address> [name]"))?;
                let (pk, addr) = split_invite(inv.trim_start_matches("hushcom:"))?;
                let addr = addr.filter(|a| good_addr(a)).ok_or_else(|| anyhow!("the invite has no address"))?;
                if pk == self.ident.pk {
                    bail!("that is you");
                }
                let name: String = clean(&rest_after(line, 2)).chars().take(40).collect();
                let h = hex(&pk);
                if let Some(c) = self.vault.coms.iter_mut().find(|c| c.pk == h) {
                    c.addr = addr.clone();
                } else {
                    if self.vault.coms.len() >= 40 {
                        bail!("you have too many communities");
                    }
                    self.vault.coms.push(ComRec { pk: h, addr: addr.clone(), name: if name.is_empty() { "Community".into() } else { name } });
                }
                self.save();
                self.dial(pk, addr);
            }
            "com_name" => {
                let h = a.get(1).ok_or_else(|| anyhow!("which community?"))?.to_string();
                let name: String = clean(&rest_after(line, 2)).chars().take(40).collect();
                if let Some(c) = self.vault.coms.iter_mut().find(|c| c.pk == h) {
                    if !name.is_empty() {
                        c.name = name;
                        self.save();
                    }
                }
            }
            "com_rm" => {
                let h = a.get(1).ok_or_else(|| anyhow!("which community?"))?.to_string();
                self.vault.coms.retain(|c| c.pk != h);
                if let Ok(pk) = unhex32(&h) {
                    if let Some(id) = self.by_peer.remove(&pk) {
                        self.conns.remove(&id);
                    }
                }
                self.com_in.retain(|(_, p, _)| *p != h);
                self.save();
            }
            "com_send" => {
                // /com_send <key> <json>
                let h = a.get(1).ok_or_else(|| anyhow!("which community?"))?;
                let pk = unhex32(h)?;
                if !self.is_com(&pk) {
                    bail!("unknown community");
                }
                let j = rest_after(line, 2);
                if j.len() > COM_MAX {
                    bail!("that is too big to send");
                }
                let Some(c) = self.by_peer.get(&pk).and_then(|id| self.conns.get(id)) else { bail!("not connected to the community yet") };
                c.link.try_send(enc(&ComFrame(j))?);
            }
            "com_ack" => {
                let n: u64 = a.get(1).ok_or_else(|| anyhow!("which number?"))?.parse()?;
                while self.com_in.front().map_or(false, |(s, _, _)| *s <= n) {
                    self.com_in.pop_front();
                }
            }
            "ctl" => {
                // delete or pin one message: /ctl {"c":"del","t":123}
                let v: serde_json::Value = serde_json::from_str(&rest_after(line, 1)).map_err(|_| anyhow!("bad request"))?;
                let key = self.convos[self.cur].key.clone().ok_or_else(|| anyhow!("open a chat first"))?;
                let me = self.ident.pk;
                if !self.apply_ctl(&key, &me, &v) {
                    bail!("you are not allowed to do that here");
                }
                let text = format!("\u{2063}{}\u{2064}", json!({"c": v["c"], "t": v["t"], "on": v["on"]}));
                self.send_ctl(&key, text).await;
            }
            "lrm" => {
                // remove one message from this device only
                let id: u64 = a.get(1).ok_or_else(|| anyhow!("which message?"))?.parse()?;
                let i = self.cur;
                self.convos[i].lines.retain(|m| m.id != id || m.id == 0);
                self.dirty = true;
            }
            "fwd" => {
                // send a copy of a message to another chat: /fwd <chat number> <text>
                let i: usize = a.get(1).ok_or_else(|| anyhow!("which chat?"))?.parse()?;
                if i >= self.convos.len() || self.convos[i].key.is_none() {
                    bail!("no such chat");
                }
                let text = rest_after(line, 2);
                let keep = self.cur;
                self.cur = i;
                self.send_text(text).await;
                self.cur = keep;
            }
            "mute" => {
                let i: usize = a.get(1).ok_or_else(|| anyhow!("usage: /mute <chat> <minutes|forever|0>"))?.parse()?;
                let key = self.convos.get(i).and_then(|c| c.key.clone()).ok_or_else(|| anyhow!("unknown chat"))?;
                let ks = key_str(&key);
                match a.get(2).copied().unwrap_or("0") {
                    "forever" => {
                        self.vault.mutes.insert(ks, FOREVER);
                    }
                    m => {
                        let mins: u64 = m.parse()?;
                        if mins == 0 {
                            self.vault.mutes.remove(&ks);
                        } else {
                            self.vault.mutes.insert(ks, now() + mins.min(525_600) * 60);
                        }
                    }
                }
                self.save();
            }
            "gpic" => {
                let g = self.admin_group()?;
                let rest = line[1..].trim_start()[4..].trim().trim_matches('"').to_string();
                if rest.is_empty() {
                    bail!("usage: /gpic <path|->");
                }
                let gid = unhex(&g.gid).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()).ok_or_else(|| anyhow!("bad group"))?;
                if rest == "-" {
                    self.edit_group(gid, vec![], |g| g.pic = None);
                    self.gc_media();
                    return Ok(());
                }
                let tx = self.loc.clone();
                let slot = format!("gp:{}", g.gid);
                self.media_err.clear();
                tokio::task::spawn_blocking(move || {
                    let r = (|| -> std::result::Result<Vec<u8>, String> {
                        use std::io::Read;
                        let mut f = std::fs::File::open(&rest).map_err(|e| e.to_string())?;
                        let mut buf = Vec::new();
                        Read::take(&mut f, media::MAX_AVATAR as u64 + 1).read_to_end(&mut buf).map_err(|e| e.to_string())?;
                        media::prepare(buf, false, media::MAX_AVATAR).map_err(|e| e.to_string())
                    })();
                    let _ = tx.send(Local::ProfMedia { slot, res: r });
                });
            }
            "presence" => {
                let rest = line[1..].trim_start()[8..].trim();
                let mut it = rest.splitn(4, char::is_whitespace);
                let status: u8 = it.next().unwrap_or("0").parse()?;
                let kind: u8 = it.next().unwrap_or("0").parse()?;
                let since: u64 = it.next().unwrap_or("0").parse()?;
                let mut p = Presence { status, kind, text: it.next().unwrap_or("").trim().to_string(), since };
                p.sanitize();
                if p != self.vault.pres {
                    self.vault.pres = p;
                    self.save();
                    self.broadcast_presence();
                }
            }
            "pair_new" => {
                if self.vault.devs.len() >= 2 {
                    bail!("two devices are already linked");
                }
                let addr = self
                    .my_addr
                    .clone()
                    .ok_or_else(|| anyhow!("your private address is not ready yet; wait until the home card says you are reachable"))?;
                let s: [u8; 16] = rand_bytes();
                self.pair = Some((s, now() + 600, 0));
                self.pair_code = format!("hushpair:{}@{}#{}", hex(&self.ident.pk), addr, hex(&s));
                self.pair_state.clear();
            }
            "pair_cancel" => {
                self.pair = None;
                self.pair_to = None;
                self.pair_state.clear();
            }
            "pair_join" => {
                let code = a.get(1).ok_or_else(|| anyhow!("paste the pairing code"))?.to_string();
                self.pair_join(&code)?;
            }
            "dev_name" => {
                let name: String = clean(line[1..].trim_start()[8..].trim()).chars().take(24).collect();
                let id = self.dev_id.clone();
                if let Some(d) = self.vault.devs.iter_mut().find(|d| d.id == id) {
                    if !name.is_empty() {
                        d.name = name;
                    }
                    self.save();
                    self.send_hello();
                }
            }
            "dev_remove" => {
                if !self.active() {
                    bail!("do this on the main device");
                }
                if self.sibling().is_none() {
                    bail!("no other device is linked");
                }
                let own = self.ident.pk;
                if self.by_peer.contains_key(&own) {
                    self.send_blob(own, vec![(4, vec![])]);
                }
                self.vault.devs.clear();
                self.vault.main.clear();
                self.vault.main_ts = 0;
                self.force_dial = false;
                self.save();
                self.by_peer.remove(&own);
                self.conns.retain(|_, c| c.peer != own);
                self.sys("The other device was unlinked.");
            }
            "takeover" => {
                let Some(sib) = self.sibling() else { bail!("no other device is linked") };
                if self.active() {
                    bail!("this device is already the main device");
                }
                if a.get(1) == Some(&"force") {
                    self.vault.main = self.dev_id.clone();
                    self.vault.main_ts = now();
                    self.force_dial = true;
                    self.save();
                    self.send_hello();
                    self.on_tick().await;
                    self.note(&format!("This device is now the main device. If “{}” was changed meanwhile, its newest changes are lost.", sib.name));
                } else if self.by_peer.contains_key(&self.ident.pk) {
                    self.send_to(self.ident.pk, &Peer::TakeOver);
                    self.note("Asking your other device to hand over…");
                } else {
                    bail!("your other device is not reachable right now");
                }
            }
            "ttl" => {
                let secs: u32 = a.get(1).ok_or_else(|| anyhow!("usage: /ttl <seconds>"))?.parse()?;
                let key = self.convos[self.cur].key.clone().ok_or_else(|| anyhow!("open a chat first"))?;
                if secs == 0 {
                    self.vault.ttl.remove(&key_str(&key));
                } else {
                    self.vault.ttl.insert(key_str(&key), secs);
                }
                self.save();
                self.prune();
                self.note(&if secs == 0 { "messages are kept".to_string() } else { format!("messages in this chat now delete after {secs} s") });
            }
            "block" | "unblock" | "ignore" | "unignore" | "unfriend" => {
                let pk = unhex32(a.get(1).ok_or_else(|| anyhow!("who?"))?)?;
                let h = hex(&pk);
                match *cmd {
                    "block" => {
                        self.block(pk);
                        self.sys(&format!("blocked {}", fp(&pk)));
                    }
                    "unblock" => {
                        self.vault.blocked.retain(|b| *b != h);
                        self.save();
                    }
                    "ignore" => {
                        if pk == self.ident.pk {
                            bail!("that's you");
                        }
                        if !self.vault.ignored.contains(&h) {
                            self.vault.ignored.push(h);
                        }
                        self.save();
                    }
                    "unignore" => {
                        self.vault.ignored.retain(|b| *b != h);
                        self.save();
                    }
                    _ => {
                        if !self.is_contact(&pk) {
                            bail!("you are not friends");
                        }
                        let n = self.name_of(&pk);
                        self.send_to(pk, &Peer::Unfriend);
                        self.remove_friend(&pk);
                        self.sys(&format!("{n} is no longer your friend"));
                    }
                }
            }
            "gleave" => {
                let key = self.convos[self.cur].key.clone();
                let Some(Key::Group(gid)) = key.clone() else { bail!("open a group chat first") };
                let g = self.group(&gid).ok_or_else(|| anyhow!("unknown group"))?;
                let me = hex(&self.ident.pk);
                if g.owner == me && g.members.iter().any(|m| m.pk != me) {
                    bail!("give the group to someone else before you leave");
                }
                if let Ok(out) = self.out_for(&Key::Group(gid)) {
                    let _ = out.emit(Kind::Leave, false, false).await;
                }
                let ks = key_str(&Key::Group(gid));
                self.vault.groups.retain(|x| x.gid != g.gid);
                self.vault.sched.retain(|s| s.key != ks);
                self.vault.ttl.remove(&ks);
                self.remove_convo(&Key::Group(gid));
                self.save();
                self.sys(&format!("You left “{}”", g.name));
            }
            "gset" => {
                let g = self.admin_group()?;
                let gid = unhex(&g.gid).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()).ok_or_else(|| anyhow!("bad group"))?;
                let val = rest_after(line, 2);
                match a.get(1).copied() {
                    Some("name") => {
                        let v: String = clean(&val).chars().take(MAX_NAME).collect();
                        if v.is_empty() {
                            bail!("the group needs a name");
                        }
                        self.edit_group(gid, vec![], |g| g.name = v);
                    }
                    Some("about") => {
                        let v: String = clean(&val).chars().take(MAX_BIO).collect();
                        self.edit_group(gid, vec![], |g| g.about = v);
                    }
                    Some("color") => {
                        let n: u32 = val.parse()?;
                        self.edit_group(gid, vec![], |g| g.color = if n == 0 { 0 } else { n | 0xFF00_0000 });
                    }
                    Some("icon") => {
                        let n: u8 = val.parse()?;
                        if n > 63 {
                            bail!("no such icon");
                        }
                        self.edit_group(gid, vec![], |g| g.icon = n);
                    }
                    _ => bail!("usage: /gset name|about|color|icon <value>"),
                }
            }
            "gkick" | "gban" => {
                let Some(Key::Group(gid)) = self.convos[self.cur].key.clone() else { bail!("open a group chat first") };
                let pk = unhex32(a.get(1).ok_or_else(|| anyhow!("who?"))?)?;
                self.remove_member(gid, pk, *cmd == "gban")?;
            }
            "gunban" => {
                let g = self.admin_group()?;
                let gid = unhex(&g.gid).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()).ok_or_else(|| anyhow!("bad group"))?;
                let t = hex(&unhex32(a.get(1).ok_or_else(|| anyhow!("who?"))?)?);
                self.edit_group(gid, vec![], |g| g.banned.retain(|b| *b != t));
            }
            "gtimeout" => {
                let g = self.admin_group()?;
                let gid = unhex(&g.gid).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()).ok_or_else(|| anyhow!("bad group"))?;
                let t = hex(&unhex32(a.get(1).ok_or_else(|| anyhow!("who?"))?)?);
                let mins: u64 = a.get(2).ok_or_else(|| anyhow!("how many minutes?"))?.parse()?;
                let me = hex(&self.ident.pk);
                if t == me || t == g.owner {
                    bail!("you cannot time out the owner or yourself");
                }
                if g.admins.contains(&t) && g.owner != me {
                    bail!("only the owner can time out an admin");
                }
                if !g.members.iter().any(|m| m.pk == t) {
                    bail!("they are not in this group");
                }
                let until = if mins == 0 { 0 } else { now() + mins.min(60 * 24 * 28) * 60 };
                self.edit_group(gid, vec![], |g| {
                    g.muted.retain(|(p, _)| *p != t);
                    if until > 0 {
                        g.muted.push((t.clone(), until));
                    }
                });
            }
            "gadmin" | "gowner" | "gshots" => {
                let g = self.admin_group()?;
                let me = hex(&self.ident.pk);
                if g.owner != me {
                    bail!("only the owner can do that");
                }
                let gid = unhex(&g.gid).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()).ok_or_else(|| anyhow!("bad group"))?;
                if *cmd == "gshots" {
                    let on = a.get(1) == Some(&"on");
                    self.edit_group(gid, vec![], |g| g.shots = on);
                    return Ok(());
                }
                let t = hex(&unhex32(a.get(1).ok_or_else(|| anyhow!("who?"))?)?);
                if t == me || !g.members.iter().any(|m| m.pk == t) {
                    bail!("pick another member of this group");
                }
                if *cmd == "gadmin" {
                    let on = a.get(2) != Some(&"off");
                    self.edit_group(gid, vec![], |g| {
                        g.admins.retain(|x| *x != t);
                        if on {
                            g.admins.push(t.clone());
                        }
                    });
                } else {
                    self.edit_group(gid, vec![], |g| {
                        g.admins.retain(|x| *x != t);
                        if !g.admins.contains(&me) {
                            g.admins.push(me.clone());
                        }
                        g.owner = t.clone();
                    });
                }
            }
            "schedule" => {
                let key = self.convos[self.cur].key.clone();
                let Some(Key::Group(gid)) = key.clone() else { bail!("scheduling works in group chats") };
                let at: u64 = a.get(1).ok_or_else(|| anyhow!("when?"))?.parse()?;
                let text: String = clean_text(&rest_after(line, 2)).chars().take(MAX_TEXT).collect();
                if text.is_empty() {
                    bail!("write a message to schedule");
                }
                if at > now() + 365 * 86400 {
                    bail!("pick a time within a year");
                }
                if self.vault.sched.len() >= 100 {
                    bail!("too many scheduled messages");
                }
                let id = u64::from_be_bytes(rand_bytes::<8>()) >> 11; // fits a JSON number exactly
                self.vault.sched.push(Sched { id, key: key_str(&Key::Group(gid)), text, at: at.max(now()) });
                self.save();
            }
            "unschedule" => {
                let id: u64 = a.get(1).ok_or_else(|| anyhow!("which one?"))?.parse()?;
                self.vault.sched.retain(|s| s.id != id);
                self.save();
            }
            "automedia" => {
                self.vault.no_auto_media = a.get(1) == Some(&"off");
                self.save();
            }
            "pset" => {
                let j = line[1..].trim_start()[4..].trim();
                let v: serde_json::Value = serde_json::from_str(j)?;
                let p = &mut self.vault.profile;
                if let Some(s) = v["name"].as_str() {
                    p.name = clean(s).chars().take(MAX_NAME).collect();
                }
                if let Some(s) = v["bio"].as_str() {
                    p.bio = clean(s).chars().take(MAX_BIO).collect();
                }
                if let Some(n) = v["color"].as_u64() {
                    p.color = if n == 0 { 0 } else { (n as u32) | 0xFF00_0000 };
                }
                if let Some(n) = v["font"].as_u64() {
                    p.font = n.min(63) as u8;
                }
                if let Some(n) = v["fx"].as_u64() {
                    p.fx = n.min(31) as u8;
                }
                if let Some(n) = v["deco"].as_u64() {
                    p.deco = n.min(63) as u8;
                }
                if let Some(n) = v["ptheme"].as_u64() {
                    p.ptheme = n.min(24) as u8;
                }
                if let Some(n) = v["card"].as_u64() {
                    p.card = n.min(2) as u8;
                }
                if let Some(n) = v["c2"].as_u64() {
                    p.c2 = if n == 0 { 0 } else { (n as u32) | 0xFF00_0000 };
                }
                self.save();
                self.broadcast_profile();
            }
            "pmedia" => {
                let rest = line[1..].trim_start()[6..].trim();
                let (slot, path) = rest.split_once(char::is_whitespace).unwrap_or((rest, ""));
                let path = path.trim().trim_matches('"').to_string();
                let (cap, video) = match slot {
                    "av" => (media::MAX_AVATAR, false),
                    "bn" => (media::MAX_BANNER, false),
                    "ef" => (media::MAX_EFFECT, true),
                    "wp" => (media::MAX_WALLPAPER, false),
                    _ => bail!("usage: /pmedia av|bn|ef|wp <path|->"),
                };
                if path.is_empty() {
                    bail!("usage: /pmedia av|bn|ef|wp <path|->");
                }
                if path == "-" {
                    let p = &mut self.vault.profile;
                    match slot {
                        "av" => p.av = None,
                        "bn" => p.bn = None,
                        "wp" => p.wp = None,
                        _ => p.ef = None,
                    }
                    self.save();
                    self.gc_media();
                    self.broadcast_profile();
                    return Ok(());
                }
                let tx = self.loc.clone();
                let slot = slot.to_string();
                self.media_err.clear();
                tokio::task::spawn_blocking(move || {
                    let r = (|| -> std::result::Result<Vec<u8>, String> {
                        use std::io::Read;
                        let mut f = std::fs::File::open(&path).map_err(|e| e.to_string())?;
                        let mut buf = Vec::new();
                        Read::take(&mut f, cap as u64 + 1).read_to_end(&mut buf).map_err(|e| e.to_string())?;
                        media::prepare(buf, video, cap).map_err(|e| e.to_string())
                    })();
                    let _ = tx.send(Local::ProfMedia { slot, res: r });
                });
            }
            "get" => {
                let n: usize = a.get(1).ok_or_else(|| anyhow!("usage: /get <n>"))?.parse()?;
                self.cmd_get(n).await?;
            }
            "files" => {
                let l: Vec<String> = self
                    .incoming
                    .iter()
                    .enumerate()
                    .map(|(i, f)| {
                        let st = match &f.st {
                            InSt::Offered => "offered".to_string(),
                            InSt::Recv { got, .. } => format!("receiving {}", human(*got)),
                            InSt::Done => "saved".into(),
                            InSt::Failed => "failed (/get to retry)".into(),
                        };
                        format!("{}. {} ({}) from {} — {st}", i + 1, safe_name(&f.offer.name), human(f.offer.size), self.name_of(&f.from))
                    })
                    .collect();
                if l.is_empty() {
                    self.note("no transfers");
                }
                for x in l {
                    self.note(&x);
                }
            }
            _ => bail!("unknown command"),
        }
        Ok(())
    }
}

/// The first megabyte of a file (enough to recognise what it is).
fn read_head(p: &std::path::Path) -> Vec<u8> {
    use std::io::Read;
    let mut b = Vec::new();
    if let Ok(f) = std::fs::File::open(p) {
        let _ = f.take(1 << 20).read_to_end(&mut b);
    }
    b
}

/// Everything after the first `n` words of a command line (which starts with `/`).
fn rest_after(line: &str, n: usize) -> String {
    let mut s = line[1..].trim_start();
    for _ in 0..n {
        s = s.trim_start().split_once(char::is_whitespace).map(|x| x.1).unwrap_or("");
    }
    s.trim().to_string()
}

fn unique(dir: &std::path::Path, name: &str) -> PathBuf {
    let p = dir.join(name);
    if !p.exists() {
        return p;
    }
    let (stem, ext) = match name.rsplit_once('.') {
        Some((s, e)) if !s.is_empty() => (s.to_string(), format!(".{e}")),
        _ => (name.to_string(), String::new()),
    };
    (1..)
        .map(|n| dir.join(format!("{stem}-{n}{ext}")))
        .find(|c| !c.exists())
        .unwrap_or(p)
}

async fn stream_file(path: PathBuf, fid: [u8; 16], out: Out) -> Result<()> {
    let mut f = tokio::fs::File::open(&path).await?;
    let size = f.metadata().await?.len();
    let total = if size == 0 { 1 } else { size.div_ceil(CHUNK as u64) };
    let mut buf = vec![0u8; CHUNK];
    for idx in 0..total {
        let n = if idx + 1 == total { (size - idx * CHUNK as u64) as usize } else { CHUNK };
        f.read_exact(&mut buf[..n]).await.map_err(|_| anyhow!("file changed while sending"))?;
        let c = Chunk { fid, idx: idx as u32, last: idx + 1 == total, data: buf[..n].to_vec() };
        out.emit(Kind::Chunk(c), false, true).await?;
    }
    Ok(())
}


/// Runs the bundled Tor for as long as the engine lives and reports how it went.
pub async fn tor_task(dir: PathBuf, port: u16, host: bool, tx: UnboundedSender<Local>) {
    match net::start_tor(&dir, port, host).await {
        Ok(t) => {
            let _ = tx.send(Local::Tor(Ok((t.socks, t.onion.clone()))));
            std::future::pending::<()>().await;
            drop(t);
        }
        Err(e) => {
            let _ = tx.send(Local::Tor(Err(e.to_string())));
        }
    }
}

// ---------------------------------------------------------------- 0.6.5: mute, presence, devices

/// A mute that never ends (year 2100).
const FOREVER: u64 = 4_102_444_800;

fn load_dev_id(dir: &PathBuf) -> String {
    let p = dir.join("device.id");
    if let Ok(s) = std::fs::read_to_string(&p) {
        let s = s.trim().to_string();
        if valid_dev(&s) {
            return s;
        }
    }
    let r: [u8; 8] = rand_bytes();
    let id = hex(&r);
    let _ = write_private(&p, id.as_bytes());
    id
}

fn valid_dev(s: &str) -> bool {
    s.len() == 16 && s.chars().all(|c| c.is_ascii_hexdigit())
}

fn ct_eq(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && a.iter().zip(b).fold(0u8, |x, (p, q)| x | (p ^ q)) == 0
}

fn good_addr(a: &str) -> bool {
    a.len() < 200 && a.contains(':') && !a.contains(char::is_whitespace)
}

impl App {
    fn mute_left(&self, k: &Option<Key>) -> u64 {
        match k {
            Some(k) => self.vault.mutes.get(&key_str(k)).copied().filter(|u| *u > now()).unwrap_or(0),
            None => 0,
        }
    }

    fn pres_json(&self, pk: &[u8; 32]) -> serde_json::Value {
        match self.pres.get(pk) {
            Some(p) if p.status != 3 => serde_json::json!({"status":p.status,"kind":p.kind,"text":p.text,"since":p.since}),
            _ => serde_json::Value::Null,
        }
    }

    fn send_presence(&self, peer: [u8; 32]) {
        if self.active() {
            self.send_to(peer, &Peer::Presence(self.vault.pres.clone()));
        }
    }

    fn broadcast_presence(&self) {
        let peers: Vec<[u8; 32]> = self.vault.contacts.iter().filter(|c| c.state == 0).filter_map(|c| unhex32(&c.pk).ok()).collect();
        for p in peers {
            if !self.is_blocked(&p) {
                self.send_presence(p);
            }
        }
    }

    fn on_presence(&mut self, peer: [u8; 32], mut p: Presence) {
        let t = now();
        if self.pres_at.get(&peer).map_or(false, |l| t.saturating_sub(*l) < 1) {
            return; // at most one update a second from anybody
        }
        self.pres_at.insert(peer, t);
        p.sanitize();
        if p.status == 3 {
            self.pres.remove(&peer);
        } else {
            self.pres.insert(peer, p);
        }
    }

    // ---- linked devices

    fn active(&self) -> bool {
        self.vault.main.is_empty() || self.vault.main == self.dev_id
    }

    fn sibling(&self) -> Option<Dev> {
        if self.vault.devs.len() != 2 {
            return None;
        }
        self.vault.devs.iter().find(|d| d.id != self.dev_id).cloned()
    }

    fn dev_label(&self) -> String {
        self.vault.devs.iter().find(|d| d.id == self.dev_id).map(|d| d.name.clone()).unwrap_or_else(|| "This device".into())
    }

    fn send_hello(&self) {
        let own = self.ident.pk;
        self.send_to(
            own,
            &Peer::DevHello { main: self.vault.main.clone(), main_ts: self.vault.main_ts, name: self.dev_label(), addr: self.my_addr.clone() },
        );
    }

    fn tick_devices(&mut self) {
        let t = now();
        if matches!(self.pair, Some((_, exp, _)) if t > exp) {
            self.pair = None;
        }
        if matches!(self.pair_to, Some((_, _, exp)) if t > exp) {
            self.pair_to = None;
            if self.pair_state != "done" {
                self.pair_state = "failed: timed out".into();
            }
        }
        self.vault.mutes.retain(|_, u| *u > t);
        let Some(sib) = self.sibling() else { return };
        // keep our own address in the shared list
        if let Some(a) = self.my_addr.clone() {
            let id = self.dev_id.clone();
            if let Some(d) = self.vault.devs.iter_mut().find(|d| d.id == id) {
                if d.addr.as_ref() != Some(&a) {
                    d.addr = Some(a);
                    self.save();
                }
            }
        }
        // the standby device (or one that just took over by force) calls the other one
        if !self.active() || self.force_dial {
            if let Some(a) = sib.addr {
                let own = self.ident.pk;
                self.dial(own, a);
            }
        }
        if self.active() && self.by_peer.contains_key(&self.ident.pk) {
            self.push_state();
        }
    }

    /// Send the whole account and the chats to our other device (main device only).
    fn push_state(&mut self) {
        let own = self.ident.pk;
        let t = now();
        if !self.active() || self.paired || !self.by_peer.contains_key(&own) || t.saturating_sub(self.sync_busy) < 15 && self.sync_busy != 0 {
            return;
        }
        let Ok(v) = serde_json::to_vec(&self.vault) else { return };
        let h = self.history_bytes();
        self.sync_busy = t;
        self.send_blob(own, vec![(2, v), (3, h)]);
    }

    fn history_bytes(&self) -> Vec<u8> {
        let mut map: HashMap<String, &[Msg]> = HashMap::new();
        for c in &self.convos {
            if let Some(k) = &c.key {
                let n = c.lines.len();
                map.insert(key_str(k), &c.lines[n.saturating_sub(500)..]);
            }
        }
        serde_json::to_vec(&map).unwrap_or_else(|_| b"{}".to_vec())
    }

    fn put_history(&mut self, pt: &[u8]) {
        let r = self.store.seal_aux("history", pt).and_then(|blob| {
            let mut out = b"HHS1".to_vec();
            out.extend(blob);
            write_private(&self.store.aux_path("history.bin"), &out)
        });
        if let Err(e) = r {
            self.sys(&format!("could not save history: {e}"));
        }
    }

    fn apply_history(&mut self, pt: &[u8]) {
        let Ok(map) = serde_json::from_slice::<HashMap<String, Vec<Msg>>>(pt) else { return };
        for (k, lines) in map {
            let Some(key) = parse_key(&k) else { continue };
            let i = self.idx_of(&key);
            self.convos[i].lines = lines;
        }
        self.dirty = true;
    }

    /// Send pieces of data (kind, bytes) over one link, in order, without blocking the engine.
    fn send_blob(&self, peer: [u8; 32], parts: Vec<(u8, Vec<u8>)>) {
        let Some(link) = self.by_peer.get(&peer).and_then(|id| self.conns.get(id)).map(|c| c.link.clone()) else { return };
        let tx = self.loc.clone();
        tokio::spawn(async move {
            'all: for (kind, data) in parts {
                if data.is_empty() {
                    if let Ok(f) = enc(&Peer::Blob { kind, idx: 0, last: true, data: vec![] }) {
                        if link.send(f).await.is_err() {
                            break 'all;
                        }
                    }
                    continue;
                }
                let total = data.len();
                for (i, ch) in data.chunks(CHUNK).enumerate() {
                    let last = (i + 1) * CHUNK >= total;
                    let Ok(f) = enc(&Peer::Blob { kind, idx: i as u32, last, data: ch.to_vec() }) else { break 'all };
                    if link.send(f).await.is_err() {
                        break 'all;
                    }
                }
            }
            let _ = tx.send(Local::Synced);
        });
    }

    /// Collect pieces; returns the whole thing after the last one. Anything odd drops it.
    fn rx_blob(&mut self, kind: u8, idx: u32, last: bool, data: Vec<u8>) -> Option<Vec<u8>> {
        let cap: usize = match kind {
            1 | 2 => 8 << 20,
            3 => 32 << 20,
            4 => 0,
            _ => return None,
        };
        let (next, buf) = self.rx.entry(kind).or_insert((0, Vec::new()));
        if idx != *next || data.len() > CHUNK || buf.len() + data.len() > cap {
            self.rx.remove(&kind);
            return None;
        }
        buf.extend_from_slice(&data);
        *next += 1;
        if !last {
            return None;
        }
        self.rx.remove(&kind).map(|(_, b)| b)
    }

    fn pair_join(&mut self, code: &str) -> Result<()> {
        let c = code.trim();
        let c = c.strip_prefix("hushpair:").unwrap_or(c);
        let (rest, sec) = c.split_once('#').ok_or_else(|| anyhow!("that is not a pairing code"))?;
        let (pkh, addr) = rest.split_once('@').ok_or_else(|| anyhow!("that is not a pairing code"))?;
        let pk = unhex32(pkh.trim())?;
        let secret: [u8; 16] = unhex(sec.trim())?.try_into().map_err(|_| anyhow!("that is not a pairing code"))?;
        if pk == self.ident.pk {
            bail!("that code belongs to this device");
        }
        if !self.vault.devs.is_empty() {
            bail!("this device is already linked");
        }
        if !self.vault.contacts.is_empty() || !self.vault.groups.is_empty() {
            bail!("linking replaces this account, so it only works on a fresh account with no friends or groups");
        }
        if !good_addr(addr.trim()) {
            bail!("that code has no usable address");
        }
        self.pair_to = Some((pk, secret, now() + 180));
        self.pair_state = "connecting".into();
        self.pair_got = 0;
        self.dial(pk, addr.trim().to_string());
        Ok(())
    }

    /// A new device presents the code from our screen.
    fn on_pair(&mut self, peer: [u8; 32], secret: [u8; 16], dev: String, name: String, addr: Option<String>) {
        let ok = match &mut self.pair {
            Some((s, exp, tries)) if now() <= *exp && *tries < 5 => {
                *tries += 1;
                ct_eq(&s[..], &secret)
            }
            _ => false,
        };
        if matches!(self.pair, Some((_, _, t)) if t >= 5) {
            self.pair = None;
        }
        if !ok || self.vault.devs.len() >= 2 || !valid_dev(&dev) || dev == self.dev_id || self.paired {
            self.send_to(peer, &Peer::PairNo);
            return;
        }
        self.pair = None;
        let mine = self.dev_label_or_default();
        if self.vault.devs.is_empty() {
            self.vault.devs.push(Dev { id: self.dev_id.clone(), name: mine, addr: self.my_addr.clone() });
        }
        let nm: String = clean(&name).chars().take(24).collect();
        self.vault.devs.push(Dev { id: dev, name: if nm.is_empty() { "New device".into() } else { nm }, addr: addr.filter(|a| good_addr(a)) });
        if self.vault.main.is_empty() {
            self.vault.main = self.dev_id.clone();
            self.vault.main_ts = now();
        }
        self.save();
        self.flush();
        let (Ok(v), h) = (serde_json::to_vec(&self.vault), self.history_bytes()) else { return };
        self.send_blob(peer, vec![(1, v), (3, h)]);
        self.sys("A new device was linked to your account.");
    }

    fn dev_label_or_default(&self) -> String {
        let l = self.dev_label();
        if l == "This device" {
            "First device".into()
        } else {
            l
        }
    }

    /// Pieces from the device we are joining.
    fn on_pair_blob(&mut self, peer: [u8; 32], kind: u8, data: Vec<u8>) {
        let Some((apk, _, _)) = self.pair_to else { return };
        if apk != peer {
            return;
        }
        if kind == 1 {
            let Ok(v) = serde_json::from_slice::<Vault>(&data) else {
                self.pair_state = "failed: the account data was damaged".into();
                return;
            };
            let good = v.ident().map(|i| i.pk == apk).unwrap_or(false) && v.devs.len() == 2 && v.devs.iter().any(|d| d.id == self.dev_id);
            if !good {
                self.pair_state = "failed: the other device sent something unexpected".into();
                self.pair_to = None;
                return;
            }
            if let Err(e) = self.store.save(&v) {
                self.pair_state = format!("failed: could not save ({e})");
                return;
            }
            self.vault = v;
            self.paired = true; // frozen until the app restarts with the new account
            self.pair_got |= 1;
        } else if kind == 3 {
            self.put_history(&data);
            self.pair_got |= 2;
        }
        if self.pair_got == 3 {
            self.pair_state = "done".into();
            self.pair_to = None;
        }
    }

    /// Frames from our other device.
    async fn on_sibling(&mut self, p: Peer) {
        let Some(sib) = self.sibling() else { return };
        let own = self.ident.pk;
        match p {
            Peer::DevHello { main, main_ts, name, addr } => {
                self.force_dial = false;
                let mut changed = false;
                if let Some(d) = self.vault.devs.iter_mut().find(|d| d.id == sib.id) {
                    let nm: String = clean(&name).chars().take(24).collect();
                    if !nm.is_empty() && d.name != nm {
                        d.name = nm;
                        changed = true;
                    }
                    if let Some(a) = addr.filter(|a| good_addr(a)) {
                        if d.addr.as_ref() != Some(&a) {
                            d.addr = Some(a);
                            changed = true;
                        }
                    }
                }
                if main_ts > self.vault.main_ts && self.vault.devs.iter().any(|d| d.id == main) && valid_dev(&main) {
                    self.vault.main = main;
                    self.vault.main_ts = main_ts;
                    changed = true;
                    if !self.active() {
                        self.go_standby();
                    }
                }
                if changed {
                    self.save();
                }
                if self.active() {
                    self.send_hello();
                    self.sync_busy = 0;
                    self.push_state();
                }
            }
            Peer::TakeOver => {
                if self.active() {
                    self.flush();
                    self.vault.main = sib.id.clone();
                    self.vault.main_ts = now().max(self.vault.main_ts + 1);
                    self.save();
                    self.sync_busy = 0;
                    // push first (it still counts as "main" for this one send), then step back
                    let (Ok(v), h) = (serde_json::to_vec(&self.vault), self.history_bytes()) else { return };
                    self.send_blob(own, vec![(2, v), (3, h)]);
                    self.go_standby();
                    self.sys(&format!("“{}” is now the main device.", sib.name));
                }
            }
            Peer::Blob { kind, idx, last, data } => {
                let Some(d) = self.rx_blob(kind, idx, last, data) else { return };
                match kind {
                    2 if !self.active() => {
                        let Ok(mut v) = serde_json::from_slice::<Vault>(&d) else { return };
                        let id = self.dev_id.clone();
                        if v.seed != self.vault.seed || !v.devs.iter().any(|x| x.id == id) {
                            return;
                        }
                        if let Some(x) = v.devs.iter_mut().find(|x| x.id == id) {
                            x.addr = self.my_addr.clone();
                        }
                        let was_active = self.active();
                        v.tz = self.vault.tz;
                        self.vault = v;
                        self.save();
                        self.rebuild();
                        if self.active() && !was_active {
                            // we were handed the main role: start talking to friends now
                            self.hist_ok = true;
                            self.on_tick().await;
                        }
                    }
                    3 if !self.active() || self.hist_ok => {
                        self.hist_ok = false;
                        self.put_history(&d);
                        self.apply_history(&d);
                    }
                    4 => self.wipe_self(),
                    _ => {}
                }
            }
            _ => {}
        }
    }

    fn go_standby(&mut self) {
        let own = self.ident.pk;
        self.conns.retain(|_, c| c.peer == own);
        self.by_peer.retain(|p, _| *p == own);
        self.dialing.retain(|p| *p == own);
        self.pres.clear();
    }

    /// Make the conversation list match the (new) vault, keeping what is already loaded.
    fn rebuild(&mut self) {
        let cur_key = self.convos.get(self.cur).and_then(|c| c.key.clone());
        let mut keys: Vec<Key> = self
            .vault
            .contacts
            .iter()
            .filter_map(|c| unhex32(&c.pk).ok().map(Key::Dm))
            .chain(self.vault.groups.iter().filter_map(|g| unhex(&g.gid).ok().and_then(|v| <[u8; 16]>::try_from(v).ok()).map(Key::Group)))
            .chain(self.vault.chans.iter().map(|c| Key::Chan(c.server.clone(), c.name.clone())))
            .collect();
        keys.dedup();
        self.convos.retain(|c| match &c.key {
            None => true,
            Some(k) => keys.contains(k),
        });
        for k in &keys {
            self.idx_of(k);
        }
        for i in 1..self.convos.len() {
            if let Some(k) = self.convos[i].key.clone() {
                self.convos[i].title = self.title(&k);
            }
        }
        self.cur = cur_key.and_then(|k| self.convos.iter().position(|c| c.key.as_ref() == Some(&k))).unwrap_or(0);
        self.refresh_allowed();
        self.dirty = true;
    }

    fn want_pic(&mut self, peer: [u8; 32], r: MediaRef) {
        if r.size == 0 || r.size as usize > media::MAX_AVATAR || self.media_path(&r.hash).exists() || self.want.contains_key(&r.hash) || self.want.len() >= 6 {
            return;
        }
        self.want.insert(r.hash, Dl { from: peer, size: r.size as usize, cap: media::MAX_AVATAR, video: false, next: 0, buf: Vec::new() });
        self.send_to(peer, &Peer::PGet { hash: r.hash });
    }

    /// This device was unlinked: forget the account so it is no longer "you".
    fn wipe_self(&mut self) {
        let seed: [u8; 32] = rand_bytes();
        let fresh = Vault { seed: hex(&seed), tz: self.vault.tz, ..Default::default() };
        let _ = self.store.save(&fresh);
        self.vault = fresh;
        let _ = std::fs::remove_file(self.store.aux_path("history.bin"));
        for d in ["media", "downloads", "sent"] {
            let _ = std::fs::remove_dir_all(self.dir.join(d));
        }
        self.conns.clear();
        self.by_peer.clear();
        self.paired = true;
        self.pair_state = "removed".into();
    }
}


/// Messages may start with a small header: `\u{2063}{json}\u{2064}text`. It carries the message id and
/// anything the app wants to attach (reply, link card); the core only reads the id and the control requests.
pub fn split_head(t: &str) -> Option<(serde_json::Value, &str)> {
    let rest = t.strip_prefix('\u{2063}')?;
    let (h, body) = rest.split_once('\u{2064}')?;
    if h.len() > 4000 {
        return None;
    }
    Some((serde_json::from_str(h).ok()?, body))
}

impl App {
    /// May `actor` change a message written by `target` (delete)?
    fn can_mod(&self, key: &Key, actor: &str, target: &str) -> bool {
        if !actor.is_empty() && actor == target {
            return true;
        }
        if let Key::Group(gid) = key {
            if let Some(g) = self.group(gid) {
                if g.owner.is_empty() {
                    return false;
                }
                if g.owner == actor {
                    return true;
                }
                if g.admins.iter().any(|a| a == actor) {
                    return !target.is_empty() && target != g.owner && !g.admins.iter().any(|a| a == target);
                }
            }
        }
        false
    }

    /// Delete or pin one message after checking the actor's rights. Returns whether it was allowed.
    fn apply_ctl(&mut self, key: &Key, actor: &[u8; 32], v: &serde_json::Value) -> bool {
        let actor_h = hex(actor);
        let me_h = hex(&self.ident.pk);
        let Some(t) = v["t"].as_u64().filter(|t| *t != 0) else { return false };
        let Some(i) = self.convos.iter().position(|c| c.key.as_ref() == Some(key)) else { return false };
        let Some(pos) = self.convos[i].lines.iter().rposition(|m| m.id == t && !m.sys) else { return false };
        let by = {
            let m = &self.convos[i].lines[pos];
            if !m.by.is_empty() { m.by.clone() } else if m.who == "you" { me_h.clone() } else { String::new() }
        };
        match v["c"].as_str() {
            Some("del") => {
                if !self.can_mod(key, &actor_h, &by) {
                    return false;
                }
                let m = &mut self.convos[i].lines[pos];
                m.del = true;
                m.pin = false;
                m.text.clear();
                m.file = None;
            }
            Some("pin") => {
                let ok = match key {
                    Key::Group(gid) => self.group(gid).map_or(false, |g| g.is_admin(&actor_h)),
                    _ => true,
                };
                if !ok {
                    return false;
                }
                let m = &mut self.convos[i].lines[pos];
                if m.del {
                    return false;
                }
                m.pin = v["on"].as_bool().unwrap_or(true);
            }
            _ => return false,
        }
        self.dirty = true;
        true
    }

    /// A delete or pin request from somebody else.
    fn on_ctl(&mut self, key: &Key, from: &[u8; 32], h: &serde_json::Value) {
        if *from == self.ident.pk {
            return;
        }
        if !self.apply_ctl(key, from, h) {
            return; // not allowed, or we do not have that message: ignored
        }
    }

    /// Send a control message without showing it as a chat line.
    async fn send_ctl(&mut self, key: &Key, text: String) {
        if !self.active() {
            return;
        }
        match self.out_for(key) {
            Ok(out) => {
                if let Ok(n) = out.emit(Kind::Text(text), true, false).await {
                    self.mark(n);
                }
            }
            Err(_) => {
                if let Key::Dm(pk) = key {
                    if let (Some(addr), Ok(f)) = (self.addr_of(pk), enc(&Peer::Text(text))) {
                        self.pending.entry(*pk).or_default().push(f);
                        self.dial(*pk, addr);
                    }
                }
            }
        }
    }
}

impl App {
    /// A friend who was saved under the temporary code name (f + the start of their key) gets their real
    /// account name as soon as we are friends and know it. Names you chose yourself are never touched.
    fn adopt_name(&mut self, pkh: &str) {
        let Some(ci) = self.vault.contacts.iter().position(|c| c.pk == pkh) else { return };
        let temp = format!("f{}", &pkh[..pkh.len().min(6)]);
        if self.vault.contacts[ci].state != 0 || self.vault.contacts[ci].name != temp {
            return;
        }
        let Some(p) = self.vault.profiles.get(pkh) else { return };
        let base: String = p
            .name
            .chars()
            .map(|c| if c.is_whitespace() { '_' } else { c })
            .filter(|c| c.is_alphanumeric() || *c == '_' || *c == '-' || *c == '.')
            .take(20)
            .collect();
        if base.is_empty() {
            return;
        }
        let mut uniq = base.clone();
        let mut i = 2;
        while self.vault.contacts.iter().any(|c| c.pk != pkh && c.name.eq_ignore_ascii_case(&uniq)) {
            uniq = format!("{base}{i}");
            i += 1;
        }
        let old = std::mem::replace(&mut self.vault.contacts[ci].name, uniq.clone());
        if let Ok(pk) = unhex32(pkh) {
            let key = Key::Dm(pk);
            if let Some(cv) = self.convos.iter_mut().find(|c| c.key.as_ref() == Some(&key)) {
                cv.title = format!("@{uniq}");
                for m in cv.lines.iter_mut() {
                    if m.who == old {
                        m.who = uniq.clone();
                    }
                }
            }
        }
        self.dirty = true;
    }
}

impl App {
    fn is_com(&self, pk: &[u8; 32]) -> bool {
        let h = hex(pk);
        self.vault.coms.iter().any(|c| c.pk == h)
    }

    /// Hand a message from a community server to the app (it asks for them with `/com_ack`).
    fn com_push(&mut self, pk: &[u8; 32], json: String) {
        self.com_seq += 1;
        self.com_in.push_back((self.com_seq, hex(pk), json));
        while self.com_in.len() > 400 {
            self.com_in.pop_front();
        }
        self.dirty = true;
    }

    fn coms_json(&self) -> Vec<serde_json::Value> {
        self.vault
            .coms
            .iter()
            .map(|c| json!({"pk": c.pk, "name": c.name, "addr": c.addr, "up": unhex32(&c.pk).ok().map_or(false, |p| self.by_peer.contains_key(&p))}))
            .collect()
    }
}
