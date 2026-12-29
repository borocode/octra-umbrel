# Octra Lite Node for Umbrel & Community App Store

[![Umbrel OS](https://img.shields.io/badge/Umbrel-Community%20App-00ff66?style=for-the-badge&logo=docker)](https://umbrel.com)
[![Architecture](https://img.shields.io/badge/Arch-amd64%20%7C%20arm64-blue?style=for-the-badge)](https://github.com/borocode/octra-umbrel)
[![License](https://img.shields.io/badge/License-MIT-black?style=for-the-badge)](LICENSE)

Run a sovereign, self-hosted **Octra Network Lite Node** directly on your **Umbrel server** (Raspberry Pi 4/5 or x86_64 Home Server). This repository serves as both a standalone **Umbrel Community App Store** and the source package ready for official submission to `getumbrel/umbrel-apps`.

The current upstream lite node lives on the [`mainnet`](https://github.com/octra-labs/lite_node/tree/mainnet) branch of `octra-labs/lite_node`. This app builds that node and runs it as an observer.

---

## Features

- **1-Click Umbrel Deployment:** Pre-configured Docker orchestration with persistent chain state at `/var/lib/octra`.
- **Integrated Web Status Dashboard:** Built-in telemetry dashboard exposed on port `8080` (accessible via Umbrel reverse proxy).
- **Multi-Architecture Support:** Native multi-stage builds compiled for both `linux/amd64` (PC / Intel / AMD) and `linux/arm64` (Raspberry Pi 4/5).
- **Mainnet Observer:** Bootstraps from the official Octra mainnet snapshot, then follows `octra-mainnet`.

---

## Umbrel App Store Installation

### Method 1: Add as a Community App Store (Instant 1-Click)

1. Open your **Umbrel Dashboard** (e.g. `http://umbrel.local`).
2. Navigate to **App Store** → Click the **Three Dots (⋮)** in the top right → **Community App Stores**.
3. Paste this repository URL:
   ```text
   https://github.com/borocode/octra-umbrel
   ```
4. Click **Add**. The **Octra Lite Node** will appear in your App Store ready to install.

---

### Method 2: Manual Local Installation via SSH

If you want to test the container directly on your Umbrel node before adding the store:

```bash
# 1. SSH into your Umbrel server
ssh umbrel@10.0.0.67

# 2. Navigate to your app-data directory
mkdir -p ~/umbrel/app-data/boro-octra-node/data
cd ~/umbrel/app-data/boro-octra-node

# 3. Clone this repository
git clone https://github.com/borocode/octra-umbrel.git temp
cp -r temp/boro-octra-node/* .
rm -rf temp

# 4. Start the app via Docker Compose
docker compose up -d
```

---

## Upgrade from 1.1.2

Version 1.1.2 ran the Devnet lite node from the upstream `main` branch and stored chain data in `/var/lib/octra/devnet`.

Version 1.2.0 follows the current upstream default, `mainnet`:

- Previous Devnet data is left untouched at `/var/lib/octra/devnet`.
- Mainnet state is stored separately at `/var/lib/octra/data`.
- The first start downloads and verifies the official mainnet snapshot. The published keys archive is about 172 GB, and the installed state needs additional space. Keep substantial free disk before upgrading.
- A new node wallet is created at `/var/lib/octra/data/wallet.json`. Back it up privately. The image does not contain wallet keys.
- The app stays in observer mode and does not enroll a validator or post a bond.

A 16 GB Raspberry Pi 5 remains a supported architecture for the observer process. Snapshot installation is the heavy step and needs disk headroom; it was not verified on a Pi in this release. Official validator guidance currently asks for more RAM and a large NVMe disk because of snapshot install, not because the running node needs a validator bond.

---

## Network & Port Allocations

| Port | Protocol | Purpose |
| :--- | :--- | :--- |
| **`8080`** | `HTTP` | Umbrel Web Status Dashboard & RPC Proxy |
| **`9000`** | `TCP/UDP` | Octra P2P Swarm Gossip |
| **`19000`** | `TCP` | Octra Consensus Network & State Sync |

The node API stays on container port `8081`. The dashboard on `8080` proxies local status from that API.

---

## Upstream pins

| Component | Revision |
| :--- | :--- |
| `octra-labs/lite_node` | `mainnet` @ `ce9cef504b9a40c9aa81ffcd70894bdc893fc9d4` |
| `octra-labs/webcli` | `main` @ `8788a535dee2b717ce99fd54def45c2f137bb197` |
| Rust | `1.88.0` |
| OCaml | `4.14.2` |

---

## Upstream Submission to Official Umbrel App Store

To submit to the official [`getumbrel/umbrel-apps`](https://github.com/getumbrel/umbrel-apps) store:

1. Fork `getumbrel/umbrel-apps`.
2. Copy the `boro-octra-node/` directory from this repository into the root of your fork.
3. Verify formatting with `npm test` or `npx prettier`.
4. Open a Pull Request: `feat: Add Octra Lite Node`.

---

## License

Packaged by [Boro Labs](https://github.com/borocode).  
Octra Network core node is developed by [Octra Labs](https://github.com/octra-labs/lite_node).
