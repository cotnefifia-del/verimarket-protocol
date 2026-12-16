import { useCallback, useMemo, useRef, useState } from 'react'
import { useQueryClient } from '@tanstack/react-query'
import { BaseError, ContractFunctionRevertedError, type Address, type Hash } from 'viem'
import {
  useAccount,
  useBlock,
  useConfig,
  useReadContract,
  useReadContracts,
  useSimulateContract,
} from 'wagmi'
import {
  readContract,
  simulateContract,
  waitForTransactionReceipt,
  writeContract,
} from 'wagmi/actions'
import {
  ADDRESSES,
  CHAIN_ID,
  approveAbi,
  mockUsdcAbi,
  oracleAbi,
  poolAbi,
} from '../contracts'

const POLL_MS = 8_000
const pool = { address: ADDRESSES.pool, abi: poolAbi, chainId: CHAIN_ID } as const
const oracle = { address: ADDRESSES.oracle, abi: oracleAbi, chainId: CHAIN_ID } as const

export enum Outcome {
  UNRESOLVED,
  YES,
  NO,
  INVALID,
}

export enum AssertionStatus {
  NONE,
  PROPOSED,
  DISPUTED,
  SETTLED,
}

export interface Position {
  yesBet: bigint
  noBet: bigint
  hasClaimed: boolean
}

export interface OracleState {
  proposer: Address
  disputer: Address
  proposedOutcome: Outcome
  finalOutcome: Outcome
  bondAmount: bigint
  proposalTime: bigint
  disputeDeadline: bigint
  status: AssertionStatus
  evidenceURI: string
}

export interface Market {
  id: bigint
  question: string
  deadline: bigint
  totalYesPool: bigint
  totalNoPool: bigint
  feeBps: bigint
  position: Position
  oracle: OracleState
}

/** Latest Sepolia block timestamp. The contracts compare against this, not the user's clock. */
export function useChainTime(): bigint | undefined {
  const { data } = useBlock({ chainId: CHAIN_ID, query: { refetchInterval: POLL_MS } })
  return data?.timestamp
}

/** Collateral token, balance, and allowances for both spenders. */
export function useCollateral() {
  const { address: user } = useAccount()
  const tokenQuery = useReadContract({ ...pool, functionName: 'collateral' })
  const address = tokenQuery.data
  const token = { address, abi: mockUsdcAbi, chainId: CHAIN_ID } as const

  const meta = useReadContracts({
    allowFailure: false,
    contracts: [
      { ...token, functionName: 'symbol' },
      { ...token, functionName: 'decimals' },
    ],
    query: { enabled: !!address, staleTime: Infinity },
  })

  const account = useReadContracts({
    allowFailure: false,
    contracts: [
      { ...token, functionName: 'balanceOf', args: [user!] },
      { ...token, functionName: 'allowance', args: [user!, ADDRESSES.pool] },
      { ...token, functionName: 'allowance', args: [user!, ADDRESSES.oracle] },
    ],
    query: { enabled: !!address && !!user, refetchInterval: POLL_MS },
  })

  return {
    address,
    symbol: meta.data?.[0] ?? 'tokens',
    decimals: meta.data?.[1],
    balance: account.data?.[0],
    poolAllowance: account.data?.[1],
    oracleAllowance: account.data?.[2],
    error: tokenQuery.error ?? meta.error,
  }
}

/** All markets, newest first, joined with the user's position and the oracle assertion. */
export function useMarkets() {
  const { address: user } = useAccount()
  const count = useReadContract({
    ...pool,
    functionName: 'nextMarketId',
    query: { refetchInterval: POLL_MS },
  })

  const ids = useMemo(
    () => Array.from({ length: Number(count.data ?? 0n) }, (_, i) => BigInt(i)).reverse(),
    [count.data],
  )
  const query = { enabled: ids.length > 0, refetchInterval: POLL_MS }

  const markets = useReadContracts({
    allowFailure: false,
    contracts: ids.map((id) => ({ ...pool, functionName: 'markets', args: [id] }) as const),
    query,
  })
  const fees = useReadContracts({
    allowFailure: false,
    contracts: ids.map((id) => ({ ...pool, functionName: 'marketFeeBps', args: [id] }) as const),
    query,
  })
  const assertions = useReadContracts({
    allowFailure: false,
    contracts: ids.map((id) => ({ ...oracle, functionName: 'assertions', args: [id] }) as const),
    query,
  })
  const positions = useReadContracts({
    allowFailure: false,
    contracts: ids.map(
      (id) => ({ ...pool, functionName: 'positions', args: [id, user!] }) as const,
    ),
    query: { ...query, enabled: query.enabled && !!user },
  })

  const data = useMemo<Market[] | undefined>(() => {
    if (count.data === 0n) return []
    if (!markets.data || !fees.data || !assertions.data || (user && !positions.data))
      return undefined
    return ids.flatMap((id, i) => {
      const m = markets.data[i]
      const a = assertions.data[i]
      const fee = fees.data[i]
      const p = user ? positions.data?.[i] : ([0n, 0n, false] as const)
      if (!m || !a || fee === undefined || !p) return []
      return [{
        id,
        question: m[0],
        deadline: m[1],
        totalYesPool: m[2],
        totalNoPool: m[3],
        feeBps: fee,
        position: { yesBet: p[0], noBet: p[1], hasClaimed: p[2] },
        oracle: {
          proposer: a[0],
          disputer: a[1],
          proposedOutcome: a[2] as Outcome,
          finalOutcome: a[3] as Outcome,
          bondAmount: a[4],
          proposalTime: a[5],
          disputeDeadline: a[6],
          status: a[7] as AssertionStatus,
          evidenceURI: a[8],
        },
      }]
    })
  }, [count.data, ids, user, markets.data, fees.data, assertions.data, positions.data])

  const error =
    count.error ?? markets.error ?? fees.error ?? assertions.error ?? positions.error
  return { data, error, isLoading: !data && !error }
}

/** What claimWinnings() will pay this user. Mirrors the contract's math. */
export function claimable(m: Market): { amount: bigint; isRefund: boolean } {
  const { yesBet, noBet, hasClaimed } = m.position
  if (hasClaimed || m.oracle.status !== AssertionStatus.SETTLED)
    return { amount: 0n, isRefund: false }

  const o = m.oracle.finalOutcome
  const winningPool = o === Outcome.YES ? m.totalYesPool : o === Outcome.NO ? m.totalNoPool : 0n
  if (winningPool === 0n) return { amount: yesBet + noBet, isRefund: true }

  const bet = o === Outcome.YES ? yesBet : noBet
  const gross = (bet * (m.totalYesPool + m.totalNoPool)) / winningPool
  return { amount: gross - ((gross - bet) * m.feeBps) / 10_000n, isRefund: false }
}

function errorMessage(e: unknown): string {
  if (e instanceof BaseError) {
    const revert = e.walk((x) => x instanceof ContractFunctionRevertedError)
    if (revert instanceof ContractFunctionRevertedError && revert.data?.errorName)
      return `Contract reverted: ${revert.data.errorName}`
    return e.shortMessage
  }
  return e instanceof Error ? e.message : String(e)
}

export interface TxState {
  pending: boolean
  step: string | null
  error: string | null
}

/** All write flows. Each call simulates first, then waits for a successful receipt. */
export function useVeriMarketActions() {
  const config = useConfig()
  const queryClient = useQueryClient()
  const { address: user, chainId } = useAccount()
  const [state, setState] = useState<TxState>({ pending: false, step: null, error: null })
  const busy = useRef(false)

  const confirm = useCallback(
    async (hash: Hash) => {
      setState((s) => ({ ...s, step: 'Waiting for confirmation…' }))
      const receipt = await waitForTransactionReceipt(config, { hash, chainId: CHAIN_ID })
      if (receipt.status !== 'success') throw new Error(`Transaction reverted: ${hash}`)
    },
    [config],
  )

  const run = useCallback(
    async (fn: (account: Address) => Promise<void>): Promise<boolean> => {
      if (busy.current) return false
      busy.current = true
      setState({ pending: true, step: null, error: null })
      try {
        if (!user) throw new Error('Connect your wallet first')
        if (chainId !== CHAIN_ID) throw new Error('Switch your wallet to Sepolia')
        await fn(user)
        setState({ pending: false, step: null, error: null })
        return true
      } catch (e) {
        setState({ pending: false, step: null, error: errorMessage(e) })
        return false
      } finally {
        busy.current = false
        void queryClient.invalidateQueries()
      }
    },
    [user, chainId, queryClient],
  )

  const ensureAllowance = useCallback(
    async (account: Address, spender: Address, amount: bigint) => {
      const address = await readContract(config, { ...pool, functionName: 'collateral' })
      const token = { address, abi: mockUsdcAbi, chainId: CHAIN_ID } as const
      const [balance, allowance] = await Promise.all([
        readContract(config, { ...token, functionName: 'balanceOf', args: [account] }),
        readContract(config, { ...token, functionName: 'allowance', args: [account, spender] }),
      ])
      if (balance < amount) throw new Error('Insufficient token balance')
      if (allowance >= amount) return

      const approve = async (value: bigint, label: string) => {
        setState((s) => ({ ...s, step: label }))
        const { request } = await simulateContract(config, {
          address, abi: approveAbi, chainId: CHAIN_ID, account,
          functionName: 'approve', args: [spender, value],
        })
        await confirm(await writeContract(config, request))
      }
      // USDT-style tokens reject changing a nonzero allowance to another nonzero value.
      if (allowance > 0n) await approve(0n, 'Reset previous approval in your wallet…')
      await approve(amount, 'Approve tokens in your wallet…')
    },
    [config, confirm],
  )

  const mint = useCallback(
    (token: Address, amount: bigint) =>
      run(async (account) => {
        setState((s) => ({ ...s, step: 'Confirm faucet in your wallet…' }))
        const { request } = await simulateContract(config, {
          address: token, abi: mockUsdcAbi, chainId: CHAIN_ID, account,
          functionName: 'faucet', args: [amount],
        })
        await confirm(await writeContract(config, request))
      }),
    [config, confirm, run],
  )

  const createMarket = useCallback(
    (question: string, durationSeconds: bigint) =>
      run(async (account) => {
        setState((s) => ({ ...s, step: 'Confirm market creation in your wallet…' }))
        const { request } = await simulateContract(config, {
          ...pool, account, functionName: 'createMarket', args: [question, durationSeconds],
        })
        await confirm(await writeContract(config, request))
      }),
    [config, confirm, run],
  )

  const placeBet = useCallback(
    (marketId: bigint, isYes: boolean, amount: bigint) =>
      run(async (account) => {
        await ensureAllowance(account, ADDRESSES.pool, amount)
        setState((s) => ({ ...s, step: 'Confirm bet in your wallet…' }))
        const { request } = await simulateContract(config, {
          ...pool, account, functionName: 'placeBet', args: [marketId, isYes, amount],
        })
        await confirm(await writeContract(config, request))
      }),
    [config, confirm, ensureAllowance, run],
  )

  const dispute = useCallback(
    (marketId: bigint) =>
      run(async (account) => {
        // The bond is locked per assertion at proposal time; don't use requiredBond().
        const a = await readContract(config, {
          ...oracle, functionName: 'assertions', args: [marketId],
        })
        if (a[7] !== AssertionStatus.PROPOSED) throw new Error('This proposal is no longer open')
        await ensureAllowance(account, ADDRESSES.oracle, a[4])
        setState((s) => ({ ...s, step: 'Confirm dispute in your wallet…' }))
        const { request } = await simulateContract(config, {
          ...oracle, account, functionName: 'disputeOutcome', args: [marketId],
        })
        await confirm(await writeContract(config, request))
      }),
    [config, confirm, ensureAllowance, run],
  )

  const settle = useCallback(
    (marketId: bigint) =>
      run(async (account) => {
        setState((s) => ({ ...s, step: 'Confirm settlement in your wallet…' }))
        const { request } = await simulateContract(config, {
          ...oracle, account, functionName: 'settleUndisputed', args: [marketId],
        })
        await confirm(await writeContract(config, request))
      }),
    [config, confirm, run],
  )

  const claim = useCallback(
    (marketId: bigint) =>
      run(async (account) => {
        setState((s) => ({ ...s, step: 'Confirm claim in your wallet…' }))
        const { request } = await simulateContract(config, {
          ...pool, account, functionName: 'claimWinnings', args: [marketId],
        })
        await confirm(await writeContract(config, request))
      }),
    [config, confirm, run],
  )

  return { ...state, mint, createMarket, placeBet, dispute, settle, claim }
}

export type VeriMarketActions = ReturnType<typeof useVeriMarketActions>

/** True only if the collateral token exposes MockUSDC's public faucet(uint256). */
export function useFaucetAvailable(token: Address | undefined): boolean | undefined {
  const sim = useSimulateContract({
    address: token,
    abi: mockUsdcAbi,
    chainId: CHAIN_ID,
    functionName: 'faucet',
    args: [1n],
    query: { enabled: !!token, retry: 1 },
  })
  if (sim.isSuccess) return true
  if (sim.isError) return false
  return undefined
}
