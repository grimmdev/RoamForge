use aes_gcm::{
    aead::{Aead, KeyInit},
    Aes256Gcm, Nonce,
};
use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use hkdf::Hkdf;
use ml_kem::{
    kem::{Decapsulate, DecapsulationKey, Encapsulate, EncapsulationKey},
    Encoded, EncodedSizeUser, KemCore, MlKem768, MlKem768Params,
};
use rand_core::{OsRng, RngCore};
use serde::{Deserialize, Serialize};
use sha2::Sha256;
use thiserror::Error;
use x25519_dalek::{PublicKey as X25519Public, StaticSecret as X25519Secret};

pub const HYBRID_PQ_VERSION: &str = "rf-pq-v1";
pub const HYBRID_PQ_ALG: &str = "X25519+ML-KEM-768+HKDF-SHA256+AES-256-GCM";
const HKDF_INFO: &[u8] = b"roamforge-hybrid-pq-store-v1";

#[derive(Debug, Error)]
pub enum CryptoError {
    #[error("Invalid base64 encoding: {0}")]
    Base64(String),
    #[error("Invalid key length")]
    InvalidKeyLength,
    #[error("Invalid nonce length")]
    InvalidNonceLength,
    #[error("Unsupported envelope version or algorithm")]
    UnsupportedFormat,
    #[error("Key encapsulation failed")]
    KemFailure,
    #[error("HKDF key derivation failed")]
    KdfFailure,
    #[error("Authenticated encryption failed")]
    EncryptFailure,
    #[error("Authenticated decryption failed")]
    DecryptFailure,
}

/// Serializable hybrid classical + post-quantum keypair (`X25519` + `ML-KEM-768`).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HybridPqKeypair {
    pub version: String,
    pub alg: String,
    pub x25519_secret_b64: String,
    pub x25519_public_b64: String,
    pub mlkem768_dk_b64: String,
    pub mlkem768_ek_b64: String,
}

/// Serializable public half used for encrypting local state.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HybridPqPublicKey {
    pub x25519_public_b64: String,
    pub mlkem768_ek_b64: String,
}

/// Versioned encrypted envelope protecting local RoamForge state at rest.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HybridPqEnvelope {
    pub version: String,
    pub alg: String,
    pub x25519_ephemeral_pub_b64: String,
    pub mlkem768_ct_b64: String,
    pub nonce_b64: String,
    pub ciphertext_b64: String,
}

impl HybridPqKeypair {
    pub fn generate() -> Self {
        let x_sec = X25519Secret::random_from_rng(OsRng);
        let x_pub = X25519Public::from(&x_sec);
        let (dk, ek) = MlKem768::generate(&mut OsRng);

        Self {
            version: HYBRID_PQ_VERSION.to_string(),
            alg: HYBRID_PQ_ALG.to_string(),
            x25519_secret_b64: B64.encode(x_sec.to_bytes()),
            x25519_public_b64: B64.encode(x_pub.as_bytes()),
            mlkem768_dk_b64: B64.encode(dk.as_bytes().as_slice()),
            mlkem768_ek_b64: B64.encode(ek.as_bytes().as_slice()),
        }
    }

    pub fn public_key(&self) -> HybridPqPublicKey {
        HybridPqPublicKey {
            x25519_public_b64: self.x25519_public_b64.clone(),
            mlkem768_ek_b64: self.mlkem768_ek_b64.clone(),
        }
    }
}

fn derive_aead_key(x_shared: &[u8; 32], kem_shared: &[u8]) -> Result<[u8; 32], CryptoError> {
    let mut ikm = Vec::with_capacity(x_shared.len() + kem_shared.len());
    ikm.extend_from_slice(x_shared);
    ikm.extend_from_slice(kem_shared);
    let hk = Hkdf::<Sha256>::new(Some(b"roamforge-hybrid-kem-salt"), &ikm);
    let mut okm = [0u8; 32];
    hk.expand(HKDF_INFO, &mut okm)
        .map_err(|_| CryptoError::KdfFailure)?;
    Ok(okm)
}

fn decode_b64(s: &str) -> Result<Vec<u8>, CryptoError> {
    B64.decode(s.trim())
        .map_err(|e| CryptoError::Base64(e.to_string()))
}

/// Encrypts `plaintext` with hybrid `X25519 + ML-KEM-768 + HKDF-SHA256 + AES-256-GCM`.
pub fn encrypt_hybrid(
    pubkey: &HybridPqPublicKey,
    plaintext: &[u8],
) -> Result<HybridPqEnvelope, CryptoError> {
    let x_pub_bytes = decode_b64(&pubkey.x25519_public_b64)?;
    let x_pub_arr: [u8; 32] = x_pub_bytes
        .try_into()
        .map_err(|_| CryptoError::InvalidKeyLength)?;
    let x_recipient = X25519Public::from(x_pub_arr);

    let eph_sec = X25519Secret::random_from_rng(OsRng);
    let eph_pub = X25519Public::from(&eph_sec);
    let x_shared = eph_sec.diffie_hellman(&x_recipient);

    let ek_bytes = decode_b64(&pubkey.mlkem768_ek_b64)?;
    let ek_encoded =
        Encoded::<EncapsulationKey<MlKem768Params>>::try_from(ek_bytes.as_slice())
            .map_err(|_| CryptoError::InvalidKeyLength)?;
    let ek = EncapsulationKey::<MlKem768Params>::from_bytes(&ek_encoded);
    let (ct, ss) = ek.encapsulate(&mut OsRng).map_err(|_| CryptoError::KemFailure)?;

    let aead_key = derive_aead_key(x_shared.as_bytes(), ss.as_slice())?;
    let cipher = Aes256Gcm::new_from_slice(&aead_key).map_err(|_| CryptoError::InvalidKeyLength)?;

    let mut nonce_bytes = [0u8; 12];
    OsRng.fill_bytes(&mut nonce_bytes);
    let nonce = Nonce::from_slice(&nonce_bytes);
    let ciphertext = cipher
        .encrypt(nonce, plaintext)
        .map_err(|_| CryptoError::EncryptFailure)?;

    Ok(HybridPqEnvelope {
        version: HYBRID_PQ_VERSION.to_string(),
        alg: HYBRID_PQ_ALG.to_string(),
        x25519_ephemeral_pub_b64: B64.encode(eph_pub.as_bytes()),
        mlkem768_ct_b64: B64.encode(ct.as_slice()),
        nonce_b64: B64.encode(nonce_bytes),
        ciphertext_b64: B64.encode(ciphertext),
    })
}

/// Decrypts a `HybridPqEnvelope` using both the classical `X25519` and post-quantum `ML-KEM-768` keys.
pub fn decrypt_hybrid(
    keypair: &HybridPqKeypair,
    env: &HybridPqEnvelope,
) -> Result<Vec<u8>, CryptoError> {
    if env.version != HYBRID_PQ_VERSION || env.alg != HYBRID_PQ_ALG {
        return Err(CryptoError::UnsupportedFormat);
    }

    let x_sec_bytes = decode_b64(&keypair.x25519_secret_b64)?;
    let x_sec_arr: [u8; 32] = x_sec_bytes
        .try_into()
        .map_err(|_| CryptoError::InvalidKeyLength)?;
    let x_sec = X25519Secret::from(x_sec_arr);

    let eph_pub_bytes = decode_b64(&env.x25519_ephemeral_pub_b64)?;
    let eph_pub_arr: [u8; 32] = eph_pub_bytes
        .try_into()
        .map_err(|_| CryptoError::InvalidKeyLength)?;
    let eph_pub = X25519Public::from(eph_pub_arr);
    let x_shared = x_sec.diffie_hellman(&eph_pub);

    let dk_bytes = decode_b64(&keypair.mlkem768_dk_b64)?;
    let dk_encoded =
        Encoded::<DecapsulationKey<MlKem768Params>>::try_from(dk_bytes.as_slice())
            .map_err(|_| CryptoError::InvalidKeyLength)?;
    let dk = DecapsulationKey::<MlKem768Params>::from_bytes(&dk_encoded);

    let ct_bytes = decode_b64(&env.mlkem768_ct_b64)?;
    let ct = ml_kem::Ciphertext::<MlKem768>::try_from(ct_bytes.as_slice())
        .map_err(|_| CryptoError::KemFailure)?;
    let ss = dk.decapsulate(&ct).map_err(|_| CryptoError::KemFailure)?;

    let aead_key = derive_aead_key(x_shared.as_bytes(), ss.as_slice())?;
    let cipher = Aes256Gcm::new_from_slice(&aead_key).map_err(|_| CryptoError::InvalidKeyLength)?;

    let nonce_bytes = decode_b64(&env.nonce_b64)?;
    if nonce_bytes.len() != 12 {
        return Err(CryptoError::InvalidNonceLength);
    }
    let nonce = Nonce::from_slice(&nonce_bytes);
    let ciphertext = decode_b64(&env.ciphertext_b64)?;

    cipher
        .decrypt(nonce, ciphertext.as_ref())
        .map_err(|_| CryptoError::DecryptFailure)
}
