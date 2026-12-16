use crate::crypto::{kdf, rand_bytes};
use crate::proto::Profile;
use blake2::{Blake2s256, Digest};
use std::collections::HashMap;
use crate::util::{hex, unhex32, write_private};
use anyhow::{anyhow, bail, Result};
use chacha20poly1305::aead::{Aead, KeyInit};
use chacha20poly1305::{Key, XChaCha20Poly1305, XNonce};
use ed25519_dalek::{Signature, Signer, SigningKey, VerifyingKey};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use zeroize::Zeroizing;

/// Long-term identity: an Ed25519 key. The public half is your ID.
pub struct Ident {
    sk: SigningKey,
    pub pk: [u8; 32],
}

impl Ident {
    pub fn new(seed: &[u8; 32]) -> Self {
        let sk = SigningKey::from_bytes(seed);
        let pk = sk.verifying_key().to_bytes();
        Self { sk, pk }
    }
    pub fn sign(&self, m: &[u8]) -> Vec<u8> {
        self.sk.sign(m).to_bytes().to_vec()
    }
}

pub fn verify(pk: &[u8; 32], msg: &[u8], sig: &[u8]) -> bool {
    let Ok(vk) = VerifyingKey::from_bytes(pk) else {
        return false;
    };
    let Ok(arr) = <[u8; 64]>::try_from(sig) else {
        return false;
    };
    vk.verify_strict(msg, &Signature::from_bytes(&arr)).is_ok()
}

/// A community server: its key, where to reach it, and the name we saw last.
#[derive(Serialize, Deserialize, Clone)]
pub struct ComRec {
    pub pk: String,
    pub addr: String,
    pub name: String,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct Contact {
    pub name: String,
    pub pk: String,
    pub addr: Option<String>,
    /// 0 = friend, 1 = saved (previewing), 2 = friend request sent.
    #[serde(default)]
    pub state: u8,
}

/// A friend request somebody sent us.
#[derive(Serialize, Deserialize, Clone)]
pub struct ReqRec {
    pub pk: String,
    pub addr: Option<String>,
    pub prof: Profile,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct Server {
    pub name: String,
    pub pk: String,
    pub addr: String,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct Member {
    pub pk: String,
    pub addr: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Default)]
pub struct GroupRec {
    pub gid: String,
    pub name: String,
    pub key: String,
    pub star_host: Option<String>,
    pub members: Vec<Member>,
    /// Public key (hex) of the owner. Empty on groups made before 0.6: those have no moderation.
    #[serde(default)]
    pub owner: String,
    #[serde(default)]
    pub admins: Vec<String>,
    #[serde(default)]
    pub banned: Vec<String>,
    /// Timed-out members: (public key hex, until unix seconds).
    #[serde(default)]
    pub muted: Vec<(String, u64)>,
    #[serde(default)]
    pub about: String,
    /// Group accent colour (ARGB, 0 = default) and icon number.
    #[serde(default)]
    pub color: u32,
    #[serde(default)]
    pub icon: u8,
    /// Owner switch: ask every member's app to block screenshots in this chat.
    #[serde(default)]
    pub shots: bool,
    /// Grows each time a member is removed and the key is replaced.
    #[serde(default)]
    pub epoch: u32,
    /// Group picture (hash and size); the bytes live with the other media.
    #[serde(default)]
    pub pic: Option<crate::proto::MediaRef>,
}

impl GroupRec {
    pub fn is_admin(&self, pk: &str) -> bool {
        !self.owner.is_empty() && (self.owner == pk || self.admins.iter().any(|a| a == pk))
    }
}

/// A message waiting for its send time (group chats only).
#[derive(Serialize, Deserialize, Clone)]
pub struct Sched {
    pub id: u64,
    /// Conversation key, as written by `key_str`.
    pub key: String,
    pub text: String,
    pub at: u64,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct ChanRec {
    pub server: String,
    pub name: String,
    pub key: String,
    pub pass: String,
}

#[derive(Serialize, Deserialize, Default, Clone)]
pub struct Vault {
    pub seed: String,
    pub tz: i32,
    pub contacts: Vec<Contact>,
    pub servers: Vec<Server>,
    pub groups: Vec<GroupRec>,
    pub chans: Vec<ChanRec>,
    #[serde(default)]
    pub requests: Vec<ReqRec>,
    #[serde(default)]
    pub profile: Profile,
    /// Contacts' profiles, by public key (hex).
    #[serde(default)]
    pub profiles: HashMap<String, Profile>,
    /// Disappearing-message timer per chat (seconds, absent = keep).
    #[serde(default)]
    pub ttl: HashMap<String, u32>,
    /// People we blocked (public key hex): their links are dropped and nothing from them is shown.
    #[serde(default)]
    pub blocked: Vec<String>,
    /// People we ignore: they stay friends but their messages are not shown.
    #[serde(default)]
    pub ignored: Vec<String>,
    #[serde(default)]
    pub sched: Vec<Sched>,
    /// Set to stop pictures, videos and audio from friends opening by themselves.
    #[serde(default)]
    pub no_auto_media: bool,
    /// Community servers we know (the app keeps what they send in memory; the server is the source of truth).
    #[serde(default)]
    pub coms: Vec<ComRec>,
    /// Muted chats: conversation key -> unix time it ends (a far date means "until I unmute").
    #[serde(default)]
    pub mutes: HashMap<String, u64>,
    /// What we show our friends right now.
    #[serde(default)]
    pub pres: crate::proto::Presence,
    /// Our linked devices (at most two) and which one receives messages.
    #[serde(default)]
    pub devs: Vec<Dev>,
    #[serde(default)]
    pub main: String,
    #[serde(default)]
    pub main_ts: u64,
}

/// One device that holds this account.
#[derive(Serialize, Deserialize, Clone, Default)]
pub struct Dev {
    pub id: String,
    pub name: String,
    pub addr: Option<String>,
}

impl Vault {
    pub fn ident(&self) -> Result<Ident> {
        Ok(Ident::new(&unhex32(&self.seed)?))
    }
}

/// Encrypted-at-rest storage: Argon2id(passphrase) -> XChaCha20-Poly1305.
pub struct Store {
    path: PathBuf,
    salt: [u8; 16],
    key: Zeroizing<[u8; 32]>,
}

pub const MAGIC: &[u8; 4] = b"HSH1";

impl Store {
    pub fn exists(path: &Path) -> bool {
        path.exists()
    }

    pub fn open(path: &Path, pass: &str) -> Result<(Store, Vault)> {
        if path.exists() {
            let raw = std::fs::read(path)?;
            if raw.len() < 4 + 16 + 24 + 16 || &raw[..4] != MAGIC {
                bail!("vault file is corrupted");
            }
            let salt: [u8; 16] = raw[4..20].try_into()?;
            let key = kdf(pass.as_bytes(), &salt)?;
            let c = XChaCha20Poly1305::new(Key::from_slice(&key[..]));
            let pt = c
                .decrypt(XNonce::from_slice(&raw[20..44]), &raw[44..])
                .map_err(|_| anyhow!("wrong passphrase (or corrupted vault)"))?;
            let v: Vault = serde_json::from_slice(&pt)?;
            Ok((Store { path: path.into(), salt, key }, v))
        } else {
            if let Some(p) = path.parent() {
                std::fs::create_dir_all(p)?;
            }
            let salt: [u8; 16] = rand_bytes();
            let key = kdf(pass.as_bytes(), &salt)?;
            let seed: [u8; 32] = rand_bytes();
            let v = Vault { seed: hex(&seed), ..Default::default() };
            let s = Store { path: path.into(), salt, key };
            s.save(&v)?;
            Ok((s, v))
        }
    }

    fn sub(&self, label: &str) -> Zeroizing<[u8; 32]> {
        let mut h = Blake2s256::new();
        h.update(b"hush-sub-v1");
        h.update(label.as_bytes());
        h.update(&self.key[..]);
        Zeroizing::new(h.finalize().into())
    }

    /// Where side files (history, media) live: next to the vault.
    pub fn aux_path(&self, name: &str) -> PathBuf {
        self.path.with_file_name(name)
    }

    /// Encrypt a side file under a key derived from the vault key.
    pub fn seal_aux(&self, label: &str, pt: &[u8]) -> Result<Vec<u8>> {
        let k = self.sub(label.split(':').next().unwrap_or(label));
        crate::crypto::seal(&k, label.as_bytes(), pt)
    }

    pub fn open_aux(&self, label: &str, blob: &[u8]) -> Result<Vec<u8>> {
        let k = self.sub(label.split(':').next().unwrap_or(label));
        crate::crypto::open(&k, label.as_bytes(), blob)
    }

    pub fn save(&self, v: &Vault) -> Result<()> {
        let c = XChaCha20Poly1305::new(Key::from_slice(&self.key[..]));
        let n: [u8; 24] = rand_bytes();
        let ct = c
            .encrypt(XNonce::from_slice(&n), serde_json::to_vec(v)?.as_slice())
            .map_err(|_| anyhow!("encrypt failed"))?;
        let mut out = MAGIC.to_vec();
        out.extend(self.salt);
        out.extend(n);
        out.extend(ct);
        write_private(&self.path, &out)
    }
}

/// Plain 0600 key file, for unattended servers (the relay).
pub fn load_or_create_key(path: &Path) -> Result<Ident> {
    if path.exists() {
        let s = std::fs::read_to_string(path)?;
        return Ok(Ident::new(&unhex32(s.trim())?));
    }
    if let Some(p) = path.parent() {
        std::fs::create_dir_all(p)?;
    }
    let seed: Zeroizing<[u8; 32]> = Zeroizing::new(rand_bytes());
    write_private(path, hex(&*seed).as_bytes())?;
    Ok(Ident::new(&seed))
}
