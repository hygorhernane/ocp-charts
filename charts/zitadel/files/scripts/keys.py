"""RSA signatures and public keys, which Python's own library lacks: taken from OpenSSL's libcrypto."""
import ctypes

C = ctypes.CDLL("libcrypto.so.3")
P, S, I = ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int
for name, result, args in [
    ("BIO_new_mem_buf", P, [ctypes.c_char_p, I]), ("BIO_s_mem", P, []), ("BIO_new", P, [P]), ("BIO_read", I, [P, P, I]), ("BIO_free", I, [P]),
    ("PEM_read_bio_PrivateKey", P, [P, P, P, P]), ("PEM_write_bio_PUBKEY", I, [P, P]), ("EVP_PKEY_get_base_id", I, [P]), ("EVP_MD_CTX_new", P, []),
    ("EVP_MD_CTX_free", None, [P]), ("EVP_sha256", P, []), ("EVP_DigestSignInit", I, [P, P, P, P, P]), ("EVP_DigestSign", I, [P, P, P, ctypes.c_char_p, S]),
]:
    f = getattr(C, name)
    f.restype, f.argtypes = result, args


def private(pem):
    bio = C.BIO_new_mem_buf(pem, len(pem))
    key = C.PEM_read_bio_PrivateKey(bio, None, None, None)
    C.BIO_free(bio)
    if not key or C.EVP_PKEY_get_base_id(key) != 6:
        raise ValueError("not a private RSA key in PEM form without a password")
    return key


def public_pem(pem):
    bio, out = C.BIO_new(C.BIO_s_mem()), ctypes.create_string_buffer(4096)
    if C.PEM_write_bio_PUBKEY(bio, private(pem)) != 1:
        raise RuntimeError("OpenSSL refused")
    n = C.BIO_read(bio, out, 4096)
    C.BIO_free(bio)
    return out.raw[:n]


def sign(pem, data):
    """RS256."""
    ctx, n = C.EVP_MD_CTX_new(), S(1024)
    out = ctypes.create_string_buffer(1024)
    if C.EVP_DigestSignInit(ctx, None, C.EVP_sha256(), None, private(pem)) != 1 or C.EVP_DigestSign(ctx, out, ctypes.byref(n), data, len(data)) != 1:
        raise RuntimeError("OpenSSL refused")
    C.EVP_MD_CTX_free(ctx)
    return out.raw[:n.value]
