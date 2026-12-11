# Contribution guidelines

## Install

You need to install [Foundry](https://www.getfoundry.sh).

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