# Kule — Official Binary Releases (`linux/amd64` & `linux/arm64`)

This public distribution repository hosts **SHA-256 checksum-verified release binaries** and the Linux installer for **[Kule](https://kule.pages.dev/)** — a self-hosted, zero-trust multi-node Docker & Linux infrastructure control plane (~15 MB single binary).

> **Source Availability:** The full Kule source code repository (`TuncayASMA/kule`) is private / invite-gated. Compiled releases published here are free to self-host for personal and internal infrastructure (up to 3 servers in Community edition) under [LICENSE](LICENSE). Commercial licenses (`Pro` & `Agency`) are available at **[kule.pages.dev](https://kule.pages.dev/)**.

## Quick Install (`v0.3.9`)

```bash
curl -fsSL https://github.com/TuncayASMA/kule-releases/releases/download/v0.3.9/install.sh -o install.sh
sudo bash ./install.sh --version v0.3.9 --role both
```

Or preview safely with `--dry-run` first:

```bash
curl -fsSL https://github.com/TuncayASMA/kule-releases/releases/download/v0.3.9/install.sh -o install.sh
sudo bash ./install.sh --version v0.3.9 --role both --dry-run
```

## Links

- **Website & Docs:** https://kule.pages.dev/
- **Turkish:** https://kule.pages.dev/tr/
- **Spanish:** https://kule.pages.dev/es/
- **Licensing & Security:** [LICENSE](LICENSE) · [LICENSE-COMMERCIAL.md](LICENSE-COMMERCIAL.md) · [SECURITY.md](SECURITY.md)
