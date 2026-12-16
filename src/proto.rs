use anyhow::Result;
use bincode::Options;
use serde::{de::DeserializeOwned, Deserialize, Serialize};

fn opts() -> impl Options {
    bincode::DefaultOptions::new().with_limit(65_536)
}

pub fn enc<T: Serialize>(v: &T) -> Result<Vec<u8>> {
    Ok(opts().serialize(v)?)
}

pub fn dec<T: DeserializeOwned>(b: &[u8]) -> Result<T> {
    Ok(opts().deserialize(b)?)
}

pub const CHUNK: usize = 32 * 1024;
pub const MAX_TEXT: usize = 4000;

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Offer {
    pub fid: [u8; 16],
    pub name: String,
    pub size: u64,
    pub hash: [u8; 32],
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Chunk {
    pub fid: [u8; 16],
    pub idx: u32,
    pub last: bool,
    pub data: Vec<u8>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct GroupInv {
    pub gid: [u8; 16],
    pub name: String,
    pub key: [u8; 32],
    pub star_host: Option<[u8; 32]>,
    pub members: Vec<([u8; 32], Option<String>)>,
    /// Who owns the group (None for groups made before 0.6).
    pub owner: Option<[u8; 32]>,
}

/// Frames exchanged over a direct, Noise-secured peer link.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub enum Peer {
    Text(String),
    Offer(Offer),
    Get { fid: [u8; 16] },
    Chunk(Chunk),
    Invite(GroupInv),
    Sealed { gid: [u8; 16], blob: Vec<u8> },
    /// Friend request: the sender's text-only profile and the address to reach them.
    Req { prof: Profile, addr: Option<String> },
    Accept,
    /// A friend's new address (after a reinstall or a new device).
    Addr(String),
    /// Sender's profile card (full for friends, text only for everyone else).
    Profile(Profile),
    /// Ask for one profile picture / banner / effect by hash.
    PGet { hash: [u8; 32] },
    PData { hash: [u8; 32], idx: u32, last: bool, data: Vec<u8> },
    /// A group's owner or an admin sends the current state of the group to a member.
    GroupSync(GroupState),
    /// You were removed from a group (`ban`: and may not come back).
    Kicked { gid: [u8; 16], ban: bool },
    /// The sender ended the friendship.
    Unfriend,
    /// What the sender is doing right now (friends only).
    Presence(Presence),
    /// A new device asks to join this account (one-time secret from the pairing code).
    Pair { secret: [u8; 16], dev: String, name: String, addr: Option<String> },
    /// The pairing code was wrong, expired or used up.
    PairNo,
    /// Big data between devices of the same account, in pieces. kind: 1 = account (pairing),
    /// 2 = account (sync), 3 = chat history.
    Blob { kind: u8, idx: u32, last: bool, data: Vec<u8> },
    /// Linked devices tell each other which one is the main device.
    DevHello { main: String, main_ts: u64, name: String, addr: Option<String> },
    /// The standby device asks to become the main device.
    TakeOver,
}

/// A friend's status and activity. Plain text only, clamped on arrival.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct Presence {
    /// 0 online, 1 away, 2 busy, 3 invisible.
    pub status: u8,
    /// 0 using Hush, 1 playing, 2 listening, 3 watching, 4 working, 5 studying, 6 streaming, 7 custom.
    pub kind: u8,
    pub text: String,
    /// When the activity began (unix seconds), 0 = no timer.
    pub since: u64,
}

impl Presence {
    pub fn sanitize(&mut self) {
        use crate::util::clean;
        if self.status > 3 {
            self.status = 0;
        }
        if self.kind > 7 {
            self.kind = 0;
        }
        self.text = clean(&self.text).chars().take(48).collect();
        if self.since > crate::util::now() {
            self.since = 0;
        }
    }
}

/// Everything a member needs to follow a group after it changed. Sent only by the owner or an admin,
/// directly over their authenticated link, so receivers know who it came from.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct GroupState {
    pub gid: [u8; 16],
    pub epoch: u32,
    pub key: [u8; 32],
    pub name: String,
    pub about: String,
    pub color: u32,
    pub icon: u8,
    pub shots: bool,
    pub owner: [u8; 32],
    pub admins: Vec<[u8; 32]>,
    pub members: Vec<([u8; 32], Option<String>)>,
    /// People taken out of the group by this update.
    pub removed: Vec<[u8; 32]>,
    pub banned: Vec<[u8; 32]>,
    pub muted: Vec<([u8; 32], u64)>,
    /// The group picture (still or animated); members ask for the bytes by hash.
    pub pic: Option<MediaRef>,
}

pub const MAX_NAME: usize = 32;
pub const MAX_BIO: usize = 200;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct MediaRef {
    pub hash: [u8; 32],
    pub size: u32,
}

/// What a person shows about themselves. Media travels separately, by hash.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct Profile {
    pub name: String,
    pub bio: String,
    pub color: u32,
    pub font: u8,
    pub fx: u8,
    pub av: Option<MediaRef>,
    pub bn: Option<MediaRef>,
    pub ef: Option<MediaRef>,
    /// Profile wallpaper (image or animation).
    pub wp: Option<MediaRef>,
    /// Custom avatar decoration (transparent image or animation).
    pub dc: Option<MediaRef>,
    /// Built-in avatar decoration, 0 = none.
    pub deco: u8,
    /// Second colour of the profile theme (0 = derive from `color`).
    pub c2: u32,
    /// Built-in profile theme preset, 0 = custom colours.
    pub ptheme: u8,
    /// How the profile card is drawn: 0 solid, 1 glass, 2 outline.
    pub card: u8,
}

impl Profile {
    /// All media slots, in a fixed order.
    pub fn refs(&self) -> [&Option<MediaRef>; 4] {
        [&self.av, &self.bn, &self.ef, &self.wp]
    }

    /// Text-only version: what strangers and pending friends may see.
    pub fn strip_media(&mut self) {
        self.av = None;
        self.bn = None;
        self.ef = None;
        self.wp = None;
        self.dc = None;
    }

    /// Everything from the wire is untrusted: clean text, clamp numbers, drop oversize media.
    pub fn sanitize(&mut self) {
        use crate::util::clean;
        self.name = clean(&self.name).chars().take(MAX_NAME).collect();
        self.bio = clean(&self.bio).chars().take(MAX_BIO).collect();
        if self.color != 0 {
            self.color |= 0xFF00_0000;
        }
        if self.font > 63 {
            self.font = 0;
        }
        if self.fx > 31 {
            self.fx = 0;
        }
        if self.deco > 63 {
            self.deco = 0;
        }
        // custom decoration uploads were removed in 0.6: they cannot have see-through backgrounds reliably
        self.dc = None;
        if self.ptheme > 24 {
            self.ptheme = 0;
        }
        if self.card > 2 {
            self.card = 0;
        }
        if self.c2 != 0 {
            self.c2 |= 0xFF00_0000;
        }
        let ok = |m: &mut Option<MediaRef>, cap: usize| {
            if matches!(m, Some(r) if r.size == 0 || r.size as usize > cap) {
                *m = None;
            }
        };
        ok(&mut self.av, crate::media::MAX_AVATAR);
        ok(&mut self.bn, crate::media::MAX_BANNER);
        ok(&mut self.ef, crate::media::MAX_EFFECT);
        ok(&mut self.wp, crate::media::MAX_WALLPAPER);
        ok(&mut self.dc, crate::media::MAX_DECO);
    }
}

impl GroupState {
    /// Everything from the wire is untrusted.
    pub fn sanitize(&mut self) {
        use crate::util::clean;
        self.name = clean(&self.name).chars().take(MAX_NAME).collect();
        self.about = clean(&self.about).chars().take(MAX_BIO).collect();
        if self.color != 0 {
            self.color |= 0xFF00_0000;
        }
        if self.icon > 63 {
            self.icon = 0;
        }
        if matches!(&self.pic, Some(p) if p.size == 0 || p.size as usize > crate::media::MAX_AVATAR) {
            self.pic = None;
        }
        self.admins.truncate(64);
        self.members.truncate(256);
        self.removed.truncate(256);
        self.banned.truncate(512);
        self.muted.truncate(256);
        for m in &mut self.members {
            if matches!(&m.1, Some(a) if a.len() >= 200) {
                m.1 = None;
            }
        }
    }
}

/// What lives inside a group/channel blob after decryption.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub enum Kind {
    Text(String),
    Offer(Offer),
    Get { fid: [u8; 16], to: [u8; 32] },
    Chunk(Chunk),
    Member { pk: [u8; 32], addr: Option<String> },
    /// The sender left the group.
    Leave,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Inner {
    pub id: [u8; 16],
    pub ts: u64,
    pub from: [u8; 32],
    pub sig: Vec<u8>,
    pub kind: Kind,
}

/// One message between a client and a community server: a single UTF-8 JSON document.
/// The documents are described in docs/COMMUNITY_PROTOCOL.md. Servers can use this crate for the link
/// (`hush::net`) and for framing (`enc` / `dec` of `ComFrame`).
#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct ComFrame(pub String);

/// Largest JSON document in one frame.
pub const COM_MAX: usize = 60_000;

/// Client -> relay.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub enum C2S {
    Join(String),
    Publish { chan: String, keep: bool, blob: Vec<u8> },
}

/// Relay -> client.
#[derive(Serialize, Deserialize, Clone, Debug)]
pub enum S2C {
    Joined(String),
    Deliver { chan: String, blob: Vec<u8> },
    Err(String),
}

fn sig_msg(aad: &[u8], id: &[u8; 16], ts: u64, kind: &Kind) -> Result<Vec<u8>> {
    Ok([b"hush-msg-v1".as_slice(), aad, id, &ts.to_be_bytes(), &enc(kind)?].concat())
}

/// Sign, pad and encrypt one group/channel message.
pub fn mk_sealed(
    id: &crate::ident::Ident,
    key: &[u8; 32],
    aad: &[u8],
    kind: Kind,
) -> Result<Vec<u8>> {
    let mid: [u8; 16] = crate::crypto::rand_bytes();
    let ts = crate::util::now();
    let sig = id.sign(&sig_msg(aad, &mid, ts, &kind)?);
    let inner = Inner { id: mid, ts, from: id.pk, sig, kind };
    crate::crypto::seal(key, aad, &crate::util::pad(enc(&inner)?))
}

/// Decrypt and verify the sender's signature.
pub fn open_sealed(key: &[u8; 32], aad: &[u8], blob: &[u8]) -> Result<Inner> {
    let pt = crate::crypto::open(key, aad, blob)?;
    let pt = crate::util::unpad(pt).ok_or_else(|| anyhow::anyhow!("bad padding"))?;
    let i: Inner = dec(&pt)?;
    let m = sig_msg(aad, &i.id, i.ts, &i.kind)?;
    if !crate::ident::verify(&i.from, &m, &i.sig) {
        anyhow::bail!("bad signature");
    }
    Ok(i)
}
