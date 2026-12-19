---
description: Build and run Vintage on a network that re-signs HTTPS with its own certificate authority.
---

# Trust your network's certificates

On some networks a company proxy, a VPN or an antivirus product re-signs HTTPS with an authority of its own.
Your computer trusts it; a container does not. The image build then stops at "certificate signer not trusted",
and the running app could not reach GitHub either.

Certificates in `deploy/certs/` become trusted by the image, while it builds and while it runs.

## Find the authority

This prints who signed the certificate a container sees for `github.com`:

```bash
docker run --rm crystallang/crystal:1.22.1 sh -c 'openssl s_client -connect github.com:443 -servername github.com </dev/null 2>/dev/null | grep "i:"'
```

## Add its certificate

Put the authority's certificate in `deploy/certs/` as PEM text in a file ending in `.crt`. One file may hold
several certificates. The folder is git-ignored.

On macOS the System keychain holds such a certificate, and this writes every one whose name contains the word
you give. Replace `Zscaler` with a word from the names the first command printed:

```bash
security find-certificate -a -c "Zscaler" -p /Library/Keychains/System.keychain > deploy/certs/network.crt
```

```bash
grep -c "BEGIN CERTIFICATE" deploy/certs/network.crt
```

The second command counts what was written; 0 means no certificate has that word in its name.

Elsewhere, ask whoever runs the network for its root certificate, or export it from your system's certificate
store.

## Build again

```bash
docker compose -f deploy/compose.yml up -d --build
```

The build prints "Trusted N more certificate(s) from deploy/certs." With no certificate in the folder nothing
changes.

## When the build refuses a file

`deploy/trust-certs.sh` runs in both stages of the image and stops the build with a sentence that names the
file:

| Message | Fix |
| :--- | :--- |
| "... is empty: the export found no certificate. Check the name it searched for." | The export matched nothing. Use another word from the authority's name |
| "... holds no PEM certificate. A binary (DER) one converts with: ..." | Convert it with the command shown: `openssl x509 -inform der -in FILE -out FILE.crt` |

## See also

- [The first installation](../../tutorials/first-installation.md), step 1, where this was first needed.
- [Deploy with Docker](deploy-with-docker.md)
