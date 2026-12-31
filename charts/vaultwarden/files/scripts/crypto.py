"""What Python's own library lacks, taken from OpenSSL's libcrypto: Argon2id, AES and RSA."""
import base64
import ctypes
import hashlib
import hmac
import os

C = ctypes.CDLL("libcrypto.so.3")
P, S, I = ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int
for name, result, args in [
    ("EVP_KDF_fetch", P, [P, ctypes.c_char_p, ctypes.c_char_p]), ("EVP_KDF_CTX_new", P, [P]), ("EVP_KDF_derive", I, [P, P, S, P]),
    ("EVP_KDF_CTX_free", None, [P]), ("EVP_CIPHER_CTX_new", P, []), ("EVP_CIPHER_CTX_free", None, [P]), ("EVP_aes_256_cbc", P, []),
    ("EVP_CipherInit_ex", I, [P, P, P, P, P, I]), ("EVP_CipherUpdate", I, [P, P, P, P, I]), ("EVP_CipherFinal_ex", I, [P, P, P]),
    ("EVP_PKEY2PKCS8", P, [P]), ("i2d_PKCS8_PRIV_KEY_INFO", I, [P, P]), ("i2d_PUBKEY", I, [P, P]), ("d2i_PUBKEY", P, [P, P, ctypes.c_long]),
    ("d2i_AutoPrivateKey", P, [P, P, ctypes.c_long]), ("EVP_PKEY_CTX_new", P, [P, P]), ("EVP_PKEY_encrypt_init", I, [P]), ("EVP_PKEY_decrypt_init", I, [P]),
    ("EVP_PKEY_CTX_set_rsa_padding", I, [P, I]), ("EVP_PKEY_encrypt", I, [P, P, P, P, S]), ("EVP_PKEY_decrypt", I, [P, P, P, P, S]),
]:
    f = getattr(C, name)
    f.restype, f.argtypes = result, args
C.EVP_PKEY_Q_keygen.restype = P


class Param(ctypes.Structure):
    _fields_ = [("key", ctypes.c_char_p), ("type", ctypes.c_uint), ("data", P), ("size", S), ("used", S)]


def ok(x):
    if not x or (isinstance(x, int) and x < 0):
        raise RuntimeError("OpenSSL refused")
    return x


def argon2id(password, memory=65540, rounds=3, lanes=4):
    """The hash in the usual text form, or None where OpenSSL has no Argon2 (clusters in FIPS mode)."""
    kdf = C.EVP_KDF_fetch(None, b"ARGON2ID", None)
    if not kdf:
        return None
    salt, keep, params = os.urandom(16), [], []
    for key, value in [(b"pass", password.encode()), (b"salt", salt), (b"iter", rounds), (b"memcost", memory), (b"lanes", lanes)]:
        b = ctypes.create_string_buffer(value, len(value)) if isinstance(value, bytes) else ctypes.c_uint32(value)
        keep.append(b)
        params.append(Param(key, 5 if isinstance(value, bytes) else 2, ctypes.addressof(b), ctypes.sizeof(b), 0))
    ctx, out = ok(C.EVP_KDF_CTX_new(kdf)), ctypes.create_string_buffer(32)
    ok(C.EVP_KDF_derive(ctx, out, 32, (Param * (len(params) + 1))(*params, Param())))
    C.EVP_KDF_CTX_free(ctx)
    text = [base64.b64encode(x).decode().rstrip("=") for x in (salt, out.raw)]
    return f"$argon2id$v=19$m={memory},t={rounds},p={lanes}${text[0]}${text[1]}"


def aes(key, iv, data, encrypt):
    ctx, out, n, m = ok(C.EVP_CIPHER_CTX_new()), ctypes.create_string_buffer(len(data) + 32), I(), I()
    ok(C.EVP_CipherInit_ex(ctx, C.EVP_aes_256_cbc(), None, key, iv, int(encrypt)))
    ok(C.EVP_CipherUpdate(ctx, out, ctypes.byref(n), data, len(data)))
    ok(C.EVP_CipherFinal_ex(ctx, ctypes.byref(out, n.value), ctypes.byref(m)))
    C.EVP_CIPHER_CTX_free(ctx)
    return out.raw[:n.value + m.value]


def seal(key, data):
    """Bitwarden's text form of something encrypted: type 2, AES-256-CBC with HMAC-SHA256."""
    data, iv = data.encode() if isinstance(data, str) else data, os.urandom(16)
    ct = aes(key[:32], iv, data, True)
    mac = hmac.new(key[32:], iv + ct, hashlib.sha256).digest()
    return "2." + "|".join(base64.b64encode(x).decode() for x in (iv, ct, mac))


def unseal(key, text):
    iv, ct, mac = (base64.b64decode(x) for x in text[2:].split("|"))
    if not hmac.compare_digest(mac, hmac.new(key[32:], iv + ct, hashlib.sha256).digest()):
        raise ValueError("wrong key")
    return aes(key[:32], iv, ct, False)


def _der(write, thing):
    buffer = P()
    n = ok(write(thing, ctypes.byref(buffer)))
    return ctypes.string_at(buffer, n)


def rsa_pair():
    """A new key: (public, private), as DER."""
    key = ok(C.EVP_PKEY_Q_keygen(None, None, b"RSA", S(2048)))
    return _der(C.i2d_PUBKEY, key), _der(C.i2d_PKCS8_PRIV_KEY_INFO, ok(C.EVP_PKEY2PKCS8(key)))


def _rsa(der, data, public):
    raw = ctypes.create_string_buffer(der, len(der))
    key = ok((C.d2i_PUBKEY if public else C.d2i_AutoPrivateKey)(None, ctypes.byref(P(ctypes.addressof(raw))), len(der)))
    ctx, n, out = ok(C.EVP_PKEY_CTX_new(key, None)), S(1024), ctypes.create_string_buffer(1024)
    ok((C.EVP_PKEY_encrypt_init if public else C.EVP_PKEY_decrypt_init)(ctx))
    ok(C.EVP_PKEY_CTX_set_rsa_padding(ctx, 4))      # OAEP
    ok((C.EVP_PKEY_encrypt if public else C.EVP_PKEY_decrypt)(ctx, out, ctypes.byref(n), data, len(data)))
    return out.raw[:n.value]


def rsa_seal(public, data):
    return "4." + base64.b64encode(_rsa(public, data, True)).decode()


def rsa_unseal(private, text):
    return _rsa(private, base64.b64decode(text[2:]), False)
