import { useState, type FormEvent } from 'react'
import { formatUnits, parseUnits } from 'viem'
import { useAccount, useConnect, useDisconnect, useSwitchChain } from 'wagmi'
import { CHAIN_ID } from './contracts'
import {
  AssertionStatus,
  Outcome,
  claimable,
  useChainTime,
  useCollateral,
  useFaucetAvailable,
  useMarkets,
  useVeriMarketActions,
  type Market,
  type VeriMarketActions,
} from './hooks/useVeriMarket'

const btn =
  'border px-3 py-2 font-mono text-xs font-semibold uppercase tracking-wider transition duration-200 outline-none focus-visible:ring-1 focus-visible:ring-cyan-neon disabled:cursor-not-allowed disabled:opacity-35 disabled:shadow-none'
const primary = `${btn} chamfer border-volt bg-volt text-void hover:not-disabled:bg-cyan-neon hover:not-disabled:border-cyan-neon`
const secondary = `${btn} border-edge text-slate-300 hover:not-disabled:border-cyan-neon hover:not-disabled:text-cyan-neon hover:not-disabled:shadow-[0_0_16px_rgb(0_240_255/0.3)]`
const yesBtn = `${btn} border-acid/60 bg-acid/10 text-acid hover:not-disabled:border-acid hover:not-disabled:bg-acid/20 hover:not-disabled:shadow-[0_0_20px_rgb(0_255_157/0.5),inset_0_0_12px_rgb(0_255_157/0.2)]`
const noBtn = `${btn} border-magenta-neon/60 bg-magenta-neon/10 text-magenta-neon hover:not-disabled:border-magenta-neon hover:not-disabled:bg-magenta-neon/20 hover:not-disabled:shadow-[0_0_20px_rgb(255_42_109/0.5),inset_0_0_12px_rgb(255_42_109/0.2)]`
const input =
  'w-full min-w-0 border border-edge bg-void/80 px-3 py-2 font-mono text-sm tracking-wider tabular-nums text-slate-100 outline-none transition placeholder:text-slate-600 focus:border-cyan-neon focus:shadow-[0_0_14px_rgb(0_240_255/0.2)]'

type Collateral = ReturnType<typeof useCollateral>

const short = (a: string) => `${a.slice(0, 6)}…${a.slice(-4)}`

function fmt(value: bigint, decimals = 6) {
  const [whole, frac = ''] = formatUnits(value, decimals).split('.')
  const grouped = BigInt(whole).toLocaleString('en-US')
  const f = frac.slice(0, 2).replace(/0+$/, '')
  return f ? `${grouped}.${f}` : grouped
}

function timeLeft(seconds: bigint) {
  const s = Number(seconds)
  if (s < 60) return '<1m'
  const d = Math.floor(s / 86400), h = Math.floor((s % 86400) / 3600), m = Math.floor((s % 3600) / 60)
  return d ? `${d}d ${h}h` : h ? `${h}h ${m}m` : `${m}m`
}

function Dot({ className = 'bg-acid', pulse = false }: { className?: string; pulse?: boolean }) {
  return (
    <span className="relative inline-flex h-2 w-2 shrink-0" aria-hidden="true">
      {pulse && <span className={`absolute inset-0 animate-ping rounded-full opacity-75 ${className}`} />}
      <span className={`relative h-2 w-2 rounded-full ${className}`} />
    </span>
  )
}

function Logo() {
  return (
    <svg className="logo-glow h-9 w-9 shrink-0" viewBox="0 0 48 48" fill="none" aria-hidden="true">
      <path d="M24 2 43 13v22L24 46 5 35V13L24 2Z" stroke="#00F0FF" strokeWidth="2" />
      <path d="M24 8 38 16v16L24 40 10 32V16L24 8Z" stroke="#00F0FF" strokeOpacity=".3" />
      <path d="m14 16 10 18" stroke="#00FF9D" strokeWidth="3.5" strokeLinecap="square" />
      <path d="M34 16 24 34" stroke="#FF2A6D" strokeWidth="3.5" strokeLinecap="square" />
      <path d="m24 12 4 4-4 4-4-4 4-4Z" fill="#FCEE09" />
    </svg>
  )
}

function WalletControls() {
  const { address, isConnected, chainId } = useAccount()
  const { connectors, connect, isPending, error } = useConnect()
  const { disconnect } = useDisconnect()
  const { switchChain, isPending: switching, error: switchError } = useSwitchChain()

  if (!isConnected) {
    // Prefer named EIP-6963 wallets; show the generic connector only if none announced.
    const named = connectors.filter((c) => c.id !== 'injected')
    const options = named.length ? named : connectors
    return (
      <div className="flex flex-wrap items-center gap-2">
        {options.map((c) => (
          <button key={c.uid} className={primary} disabled={isPending}
            onClick={() => connect({ connector: c, chainId: CHAIN_ID })}>
            {'>'} Connect {c.name === 'Injected' ? 'wallet' : c.name}
          </button>
        ))}
        {error && <span className="text-xs text-magenta-neon">{error.message.split('\n')[0]}</span>}
      </div>
    )
  }
  return (
    <div className="flex flex-wrap items-center gap-2">
      {chainId !== CHAIN_ID ? (
        <button className={`${btn} border-volt bg-volt/10 text-volt hover:not-disabled:shadow-[0_0_18px_rgb(252_238_9/0.45)]`} disabled={switching}
          onClick={() => switchChain({ chainId: CHAIN_ID })}>
          Switch to Sepolia
        </button>
      ) : (
        <span className="flex items-center gap-2 border border-acid/40 bg-acid/5 px-3 py-2 font-mono text-xs tracking-wider text-acid">
          <Dot pulse /> SEPOLIA // LIVE
        </span>
      )}
      <button className={secondary} title="Disconnect" onClick={() => disconnect()}>
        <span className="normal-case tabular-nums">{short(address!)}</span> // Disconnect
      </button>
      {switchError && <span className="text-xs text-magenta-neon">{switchError.message.split('\n')[0]}</span>}
    </div>
  )
}

function TopBar({ token, actions, ready }: { token: Collateral; actions: VeriMarketActions; ready: boolean }) {
  const faucet = useFaucetAvailable(token.address)
  return (
    <header className="border-b border-edge bg-void/80 backdrop-blur">
      <div className="mx-auto flex max-w-7xl flex-wrap items-center justify-between gap-3 px-4 py-3">
        <div className="flex items-center gap-3">
          <Logo />
          <h1 className="text-base font-bold tracking-[0.18em] sm:text-lg">
            VERIMARKET <span className="text-magenta-neon">//</span>{' '}
            <span className="text-cyan-neon [text-shadow:0_0_12px_rgb(0_240_255/0.8)]">PROTOCOL</span>
          </h1>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          {token.balance !== undefined && token.decimals !== undefined && (
            <span className="border border-edge bg-panel/90 px-3 py-2 font-mono text-xs tracking-wider tabular-nums">
              <span className="text-slate-500">BAL:</span> {fmt(token.balance, token.decimals)}{' '}
              <span className="text-cyan-neon">{token.symbol}</span>
            </span>
          )}
          <button
            className={`${btn} border-cyan-neon/70 text-cyan-neon shadow-[0_0_12px_rgb(0_240_255/0.2)] hover:not-disabled:bg-cyan-neon/10 hover:not-disabled:shadow-[0_0_22px_rgb(0_240_255/0.55)]`}
            disabled={!ready || actions.pending || !faucet || token.decimals === undefined}
            title={faucet === false ? 'This collateral token has no public faucet()' : 'Mint 1,000 test tokens'}
            onClick={() => actions.mint(token.address!, parseUnits('1000', token.decimals!))}>
            {faucet === false ? 'FAUCET::OFFLINE' : <>+1,000 <span className="normal-case">mUSDC</span> FAUCET</>}
          </button>
          <WalletControls />
        </div>
      </div>
    </header>
  )
}

const FILTERS = ['ALL', 'OPEN', 'DISPUTED', 'SETTLED'] as const
type Filter = (typeof FILTERS)[number]

function inFilter(m: Market, filter: Filter) {
  const s = m.oracle.status
  switch (filter) {
    case 'ALL': return true
    case 'OPEN': return s === AssertionStatus.NONE || s === AssertionStatus.PROPOSED
    case 'DISPUTED': return s === AssertionStatus.DISPUTED
    case 'SETTLED': return s === AssertionStatus.SETTLED
  }
}

function TelemetryBar({ markets, now, token }: { markets: Market[] | undefined; now: bigint | undefined; token: Collateral }) {
  const { isConnected, chainId } = useAccount()
  const volume = markets?.reduce((sum, m) => sum + m.totalYesPool + m.totalNoPool, 0n)
  const active = now === undefined ? undefined
    : markets?.filter((m) => m.oracle.status === AssertionStatus.NONE && now < m.deadline).length
  const network = !isConnected
    ? { label: 'WALLET::OFFLINE', text: 'text-slate-400', dot: 'bg-slate-500', pulse: false }
    : chainId === CHAIN_ID
      ? { label: 'SEPOLIA // LIVE', text: 'text-acid', dot: 'bg-acid', pulse: true }
      : { label: 'WRONG_NETWORK', text: 'text-volt', dot: 'bg-volt', pulse: true }
  const cell = 'min-w-0 bg-panel/90 px-4 py-3'
  const label = 'font-mono text-[10px] uppercase tracking-[0.2em] text-slate-500'
  return (
    <dl className="grid gap-px border border-edge bg-edge sm:grid-cols-3">
      <div className={cell}>
        <dt className={label}>Total pool volume</dt>
        <dd className="mt-1 break-words font-mono text-lg tracking-wider tabular-nums text-cyan-neon">
          {volume === undefined || token.decimals === undefined ? '---' : <>{fmt(volume, token.decimals)} <span className="text-xs text-slate-400">{token.symbol}</span></>}
        </dd>
      </div>
      <div className={cell}>
        <dt className={label}>Active markets</dt>
        <dd className="mt-1 font-mono text-lg tracking-wider tabular-nums text-volt">
          {active === undefined ? '---' : String(active).padStart(3, '0')}
        </dd>
      </div>
      <div className={cell}>
        <dt className={label}>Network status</dt>
        <dd className={`mt-1 flex min-h-7 items-center gap-2 font-mono text-sm tracking-wider ${network.text}`}>
          <Dot className={network.dot} pulse={network.pulse} /> {network.label}
        </dd>
      </div>
    </dl>
  )
}

const UNITS = { minutes: 60, hours: 3600, days: 86400 } as const

function CreateMarketForm({ actions, ready }: { actions: VeriMarketActions; ready: boolean }) {
  const [question, setQuestion] = useState('')
  const [amount, setAmount] = useState('1')
  const [unit, setUnit] = useState<keyof typeof UNITS>('days')
  const seconds = Math.floor(Number(amount) * UNITS[unit])
  const validDuration = Number.isFinite(seconds) && seconds >= 60 && seconds <= 365 * 86400

  async function submit(e: FormEvent) {
    e.preventDefault()
    if (await actions.createMarket(question.trim(), BigInt(seconds))) setQuestion('')
  }

  return (
    <form onSubmit={submit} className="hud space-y-4 p-4">
      <div className="flex items-center justify-between border-b border-edge pb-3">
        <h2 className="font-semibold tracking-[0.18em] text-cyan-neon">INITIATE MARKET</h2>
        <span className="font-mono text-[10px] tracking-wider text-slate-500">
          SYS.DEPLOY<span className="animate-blink text-volt">_</span>
        </span>
      </div>
      <label className="block space-y-2 font-mono text-[10px] uppercase tracking-[0.2em] text-slate-500">
        {'>'} Query string
        <textarea className={`${input} normal-case`} rows={4} value={question}
          placeholder="Will ETH close above $5,000 on Dec 31?"
          onChange={(e) => setQuestion(e.target.value)} />
      </label>
      <label className="block space-y-2 font-mono text-[10px] uppercase tracking-[0.2em] text-slate-500">
        {'>'} Betting closes in
        <div className="flex gap-2">
          <input className={input} type="number" min="0" step="any" value={amount}
            onChange={(e) => setAmount(e.target.value)} />
          <select className={`${input} uppercase`} value={unit}
            onChange={(e) => setUnit(e.target.value as keyof typeof UNITS)}>
            {Object.keys(UNITS).map((u) => <option key={u}>{u}</option>)}
          </select>
        </div>
      </label>
      {!validDuration && <p className="font-mono text-xs text-volt">ERR: duration must be between 1 minute and 365 days.</p>}
      <button className={`${primary} w-full py-3`}
        disabled={!ready || actions.pending || !question.trim() || !validDuration}>
        Deploy market
      </button>
    </form>
  )
}

function statusOf(m: Market, now: bigint) {
  const amber = { color: 'border-volt/50 bg-volt/5 text-volt', dot: 'bg-volt', pulse: true }
  switch (m.oracle.status) {
    case AssertionStatus.SETTLED:
      return { labels: ['ORACLE::VERIFIED', `OUTCOME: ${Outcome[m.oracle.finalOutcome]}`], color: 'border-acid/50 bg-acid/5 text-acid', dot: 'bg-acid', pulse: false }
    case AssertionStatus.DISPUTED:
      return { labels: ['STATUS: DISPUTED', 'AWAITING RESOLVER'], color: 'border-magenta-neon/50 bg-magenta-neon/5 text-magenta-neon', dot: 'bg-magenta-neon', pulse: true }
    case AssertionStatus.PROPOSED:
      return now < m.oracle.disputeDeadline
        ? { ...amber, labels: [`PROPOSED: ${Outcome[m.oracle.proposedOutcome]}`, `T-${timeLeft(m.oracle.disputeDeadline - now)} TO DISPUTE`] }
        : { ...amber, labels: [`PROPOSED: ${Outcome[m.oracle.proposedOutcome]}`, 'READY TO FINALIZE'] }
    default:
      return now < m.deadline
        ? { labels: ['STATUS: OPEN', `T-${timeLeft(m.deadline - now)}`], color: 'border-cyan-neon/50 bg-cyan-neon/5 text-cyan-neon', dot: 'bg-cyan-neon', pulse: true }
        : { labels: ['STATUS: CLOSED', 'AWAITING AI PROPOSAL'], color: 'border-edge text-slate-400', dot: 'bg-slate-500', pulse: false }
  }
}

function MarketCard({ m, now, token, actions, ready }: {
  m: Market; now: bigint; token: Collateral; actions: VeriMarketActions; ready: boolean
}) {
  const [value, setValue] = useState('')
  const decimals = token.decimals ?? 6
  let amount = 0n
  try {
    if (/^\d*\.?\d*$/.test(value) && (value.split('.')[1]?.length ?? 0) <= decimals)
      amount = parseUnits(value, decimals)
  } catch { /* incomplete input */ }

  const total = m.totalYesPool + m.totalNoPool
  const yesPct = total === 0n ? 50 : Number((m.totalYesPool * 10_000n) / total) / 100
  const status = statusOf(m, now)
  const { oracle: o, position: p } = m
  const open = o.status === AssertionStatus.NONE && now < m.deadline
  const proposed = o.status === AssertionStatus.PROPOSED
  const payout = claimable(m)
  const disabled = !ready || actions.pending
  const evidence = /^ipfs:\/\//.test(o.evidenceURI)
    ? `https://ipfs.io/ipfs/${o.evidenceURI.slice(7)}`
    : /^https?:\/\//.test(o.evidenceURI) ? o.evidenceURI : null

  async function bet(isYes: boolean) {
    if (await actions.placeBet(m.id, isYes, amount)) setValue('')
  }

  return (
    <article className="hud space-y-4 p-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <span className="font-mono text-xs tracking-wider tabular-nums text-slate-500">
          MKT <span className="text-magenta-neon">//</span> #{m.id.toString().padStart(3, '0')}
        </span>
        <div className={`flex flex-wrap items-center gap-x-3 gap-y-1 border px-2.5 py-1 font-mono text-[10px] tracking-wider tabular-nums ${status.color}`}>
          <Dot className={status.dot} pulse={status.pulse} />
          {status.labels.map((l) => <span key={l}>{l}</span>)}
        </div>
      </div>

      <h3 className="min-w-0 break-words text-lg font-medium leading-snug">{m.question}</h3>

      <div>
        <div className="mb-2 grid grid-cols-2 gap-2 font-mono tracking-wider tabular-nums">
          <div className="min-w-0 text-acid">
            <div className="text-[10px] tracking-[0.2em] opacity-70">YES</div>
            <div className="text-xs sm:text-sm">
              <span className="font-semibold [text-shadow:0_0_10px_rgb(0_255_157/0.8)]">{yesPct.toFixed(1)}%</span> // {(yesPct / 100).toFixed(2)} {token.symbol}
            </div>
          </div>
          <div className="min-w-0 text-right text-magenta-neon">
            <div className="text-[10px] tracking-[0.2em] opacity-70">NO</div>
            <div className="text-xs sm:text-sm">
              <span className="font-semibold [text-shadow:0_0_10px_rgb(255_42_109/0.8)]">{(100 - yesPct).toFixed(1)}%</span> // {((100 - yesPct) / 100).toFixed(2)} {token.symbol}
            </div>
          </div>
        </div>
        <div className="flex h-2.5 gap-0.5">
          {yesPct > 0 && (
            <div className="bg-acid shadow-[0_0_14px_rgb(0_255_157/0.75)] transition-[width] duration-500" style={{ width: `${yesPct}%` }} />
          )}
          {yesPct < 100 && (
            <div className="flex-1 bg-magenta-neon shadow-[0_0_14px_rgb(255_42_109/0.75)]" />
          )}
        </div>
        <div className="mt-2 flex justify-between gap-2 font-mono text-[10px] tracking-wider tabular-nums text-slate-500">
          <span>POOL {fmt(m.totalYesPool, decimals)}</span>
          <span className="text-right">POOL {fmt(m.totalNoPool, decimals)}</span>
        </div>
      </div>

      {(p.yesBet > 0n || p.noBet > 0n) && (
        <p className="border-l-2 border-cyan-neon/60 pl-3 font-mono text-xs tracking-wider tabular-nums text-slate-400">
          POSITION: <span className="text-acid">{fmt(p.yesBet, decimals)} YES</span> | <span className="text-magenta-neon">{fmt(p.noBet, decimals)} NO</span>
          {p.hasClaimed && <span className="text-volt"> [CLAIMED]</span>}
        </p>
      )}

      {o.status !== AssertionStatus.NONE && (
        <div className="border border-edge bg-void/80 font-mono text-xs">
          <div className="flex items-center justify-between border-b border-edge bg-cyan-neon/5 px-3 py-1.5 text-[10px] tracking-[0.2em] text-cyan-neon">
            <span>ORACLE TELEMETRY</span>
            <span aria-hidden="true">[■■□]</span>
          </div>
          <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-1.5 p-3 tracking-wider tabular-nums">
            <dt className="text-slate-500">PROPOSAL</dt>
            <dd className={o.proposedOutcome === Outcome.YES ? 'text-acid' : o.proposedOutcome === Outcome.NO ? 'text-magenta-neon' : 'text-volt'}>{Outcome[o.proposedOutcome]}</dd>
            <dt className="text-slate-500">PROPOSER</dt><dd>{short(o.proposer)}</dd>
            <dt className="text-slate-500">BOND</dt><dd className="text-volt">{fmt(o.bondAmount, decimals)} {token.symbol}</dd>
            {BigInt(o.disputer) !== 0n && (<>
              <dt className="text-slate-500">DISPUTER</dt><dd>{short(o.disputer)}</dd>
            </>)}
            {o.evidenceURI && (<>
              <dt className="text-slate-500">EVIDENCE</dt>
              <dd className="min-w-0 break-all">
                {evidence
                  ? <a className="text-cyan-neon underline underline-offset-4 hover:text-volt" href={evidence} target="_blank" rel="noreferrer">{o.evidenceURI}</a>
                  : o.evidenceURI}
              </dd>
            </>)}
          </dl>
        </div>
      )}

      {open && (
        <div className="flex flex-col gap-2 sm:flex-row">
          <input className={input} inputMode="decimal" placeholder={`AMOUNT // ${token.symbol}`}
            aria-label="Bet amount" value={value} onChange={(e) => setValue(e.target.value)} />
          <div className="grid grid-cols-2 gap-2 sm:shrink-0">
            <button className={yesBtn} disabled={disabled || amount === 0n} onClick={() => bet(true)}>Bet YES</button>
            <button className={noBtn} disabled={disabled || amount === 0n} onClick={() => bet(false)}>Bet NO</button>
          </div>
        </div>
      )}

      {proposed && now < o.disputeDeadline && (
        <button className={`${noBtn} w-full`} disabled={disabled} onClick={() => actions.dispute(m.id)}>
          Dispute // bond {fmt(o.bondAmount, decimals)} {token.symbol}
        </button>
      )}
      {proposed && now >= o.disputeDeadline && (
        <button className={`${primary} w-full`} disabled={disabled} onClick={() => actions.settle(m.id)}>
          Finalize outcome
        </button>
      )}
      {payout.amount > 0n && (
        <button className={`${primary} w-full`} disabled={disabled} onClick={() => actions.claim(m.id)}>
          {payout.isRefund ? 'Claim refund' : 'Claim winnings'} // {fmt(payout.amount, decimals)} {token.symbol}
        </button>
      )}
    </article>
  )
}

export default function App() {
  const { isConnected, chainId } = useAccount()
  const ready = isConnected && chainId === CHAIN_ID
  const token = useCollateral()
  const markets = useMarkets()
  const now = useChainTime()
  const actions = useVeriMarketActions()
  const error = markets.error ?? token.error
  const [filter, setFilter] = useState<Filter>('ALL')
  const visible = markets.data?.filter((m) => inFilter(m, filter))

  return (
    <div className="min-h-screen">
      <TopBar token={token} actions={actions} ready={ready} />
      <div className="mx-auto max-w-7xl px-4 pt-6">
        <TelemetryBar markets={markets.data} now={now} token={token} />
      </div>
      <main className="mx-auto grid max-w-7xl items-start gap-6 px-4 py-6 lg:grid-cols-[340px_minmax(0,1fr)]">
        <aside className="min-w-0 space-y-3 lg:sticky lg:top-4">
          <CreateMarketForm actions={actions} ready={ready} />
          {!ready && (
            <p className="font-mono text-[11px] tracking-wider text-slate-500">
              {'// '}{isConnected ? 'Switch to Sepolia to send transactions.' : 'Connect a wallet to create markets or bet.'}
            </p>
          )}
          <div aria-live="polite">
            {actions.pending && (
              <p className="border border-volt/50 bg-volt/5 p-3 font-mono text-xs tracking-wider text-volt">
                {'> '}{actions.step ?? 'Preparing…'}<span className="animate-blink">█</span>
              </p>
            )}
            {actions.error && (
              <p role="alert" className="break-words border border-magenta-neon/60 bg-magenta-neon/10 p-3 font-mono text-xs tracking-wider text-magenta-neon">
                ERR:: {actions.error}
              </p>
            )}
          </div>
        </aside>
        <section className="min-w-0 space-y-4">
          <div className="grid grid-cols-2 gap-2 sm:flex" role="group" aria-label="Filter markets">
            {FILTERS.map((f) => (
              <button key={f} type="button" aria-pressed={f === filter} onClick={() => setFilter(f)}
                className={f === filter
                  ? `${btn} border-cyan-neon bg-cyan-neon text-void shadow-[0_0_18px_rgb(0_240_255/0.45)]`
                  : secondary}>
                [{f}]
              </button>
            ))}
          </div>
          {error && (
            <p className="break-words border border-magenta-neon/60 bg-magenta-neon/10 p-3 font-mono text-xs text-magenta-neon">
              ERR:: Could not read from Sepolia: {error.message.split('\n')[0]}
            </p>
          )}
          {!error && (markets.isLoading || now === undefined) && <p className="font-mono text-xs tracking-wider text-cyan-neon">{'> '}SYNCING MARKETS<span className="animate-blink">█</span></p>}
          {markets.data?.length === 0 && <p className="font-mono text-xs tracking-wider text-slate-500">{'// '}NO MARKETS FOUND. Initiate the first one.</p>}
          {!!markets.data?.length && visible?.length === 0 && <p className="font-mono text-xs tracking-wider text-slate-500">{'// '}NO MARKETS MATCH [{filter}]</p>}
          {now !== undefined && visible?.map((m) => (
            <MarketCard key={m.id.toString()} m={m} now={now} token={token} actions={actions} ready={ready} />
          ))}
        </section>
      </main>
    </div>
  )
}
