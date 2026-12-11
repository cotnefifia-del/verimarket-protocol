# Contribution guidelines

## Install

You need to install [Foundry](https://www.getfoundry.sh), and `make`.

```bash
git clone --recurse-submodules
cp .env.example .env
```

Put your own keys in `.env`.

## Versioning

### Solidity compiler

To change the Solidity VSCode extension's compiler version: <kbd>CMD-SHIFT-P</kbd> / <kbd>CTRL-SHIFT-P</kbd> and choose _Solidity: Change workspace compiler version_.

To change the Foundry compiler version: change in [`foundry.toml`](foundry.toml).

Keep them in sync.

## Deploy

### Staging on Sepolia

You need to have a wallet named `deployer_sepolia` with your private key for Sepolia. Do once:

```bash
cast wallet import deployer_sepolia --
interactive
```

You need to have a valid `SEPOLIA_RPC_URL` and `ETHERSCAN_API_KEY` in `.env`.

To deploy, every time, do:

```bash
make deploy-sepolia
```
