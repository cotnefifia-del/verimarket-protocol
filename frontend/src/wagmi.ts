import { createConfig, http } from 'wagmi'
import { sepolia } from 'wagmi/chains'
import { injected } from 'wagmi/connectors'

const rpcUrl =
  import.meta.env.VITE_SEPOLIA_RPC_URL || 'https://ethereum-sepolia-rpc.publicnode.com'

export const config = createConfig({
  chains: [sepolia],
  // EIP-6963 discovery lists MetaMask (and any other installed wallet) by name;
  // injected() is the fallback for wallets that only expose window.ethereum.
  multiInjectedProviderDiscovery: true,
  connectors: [injected()],
  transports: { [sepolia.id]: http(rpcUrl) },
})

declare module 'wagmi' {
  interface Register {
    config: typeof config
  }
}
