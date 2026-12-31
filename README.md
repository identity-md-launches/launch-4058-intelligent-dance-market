# Intelligent Dance Market (IDM)

[`IDMToken`](src/IDMToken.sol) is a fixed-supply ERC-20. Its constructor mints
**1,000,000,000 IDM** once to the account that creates the contract. The mint
emits one `Transfer` from the zero address. Every subsequent transfer moves
the exact amount requested or reverts.

## Deployment

| Parameter | Value |
| --- | --- |
| Target | Ethereum mainnet (chain ID 1) |
| Contract | `src/IDMToken.sol:IDMToken` |
| Constructor arguments | None (`[]`) |
| Deployment value | 0 ETH |
| Name and symbol | Intelligent Dance Market / IDM |
| Decimals | 18 |
| Total supply in base units | `1000000000000000000000000000` |
| Initial holder | `msg.sender` in the constructor |

Use the creation bytecode from `out/IDMToken.sol/IDMToken.json`. There are
no library links, initializer calls, or companion contracts. The launch
operator prepares the manifest separately and deploys through
`ProjectFactory.launchCustom`. This makes the factory the initial holder.
Deploying directly from a wallet would give that wallet the entire supply.

The factory handles distribution. The supplied launch terms allocate
100,000,000 IDM to the swarm distributor, budget 800,000,000 IDM for the
Uniswap v4 pool, and send the remainder to
`0xff3e8d9ba776662ca6ed1420ee366afb436d2684`. The paired asset is **IMD**
at `0xd34a99bc0f67ae1bbd63c660e6d0b0dd03e263b7`. The launch uses a
1.25% pool fee, tick spacing of 60, and an opening market cap of 11,000 IMD.
These are launch parameters. The token charges no transfer fee and gives
no address special permissions.

## After launch

- The operator should verify the deployed source and bytecode, then check
  the mint and distribution events against the launch terms. The factory
  can forward the supply in the same transaction as creation.
- No token configuration or ongoing administration is required. There is
  no owner, upgrade path, further issuance, burn, freeze, or recovery mechanism.
- Holders control transfers and approvals. A maximum `uint256` allowance
  stays in force until replaced or revoked. Approve only the required amount
  and use `approve(spender, 0)` to revoke it. IDM sent to the token contract
  itself cannot be recovered.

## Build and test

Foundry uses Solidity 0.8.26, the Cancun EVM, 200 optimizer runs, and
`bytecode_hash = "none"`. With the pinned compiler installed, the project
builds offline. The required Solidity sources from
[`@openzeppelin/contracts` 5.4.0](https://www.npmjs.com/package/@openzeppelin/contracts/v/5.4.0)
and their [MIT license](lib/openzeppelin-contracts/LICENSE) are vendored
under `lib/openzeppelin-contracts`.

```sh
forge build
FOUNDRY_FUZZ_SEED=0x92d9715583f7b269d5265125de2ce9221829d59999ceda1d81183ff81a5ecc36 forge test --fuzz-runs 10000
forge fmt --check
```

The [tests](test/IDMToken.t.sol) check creation with CREATE and CREATE2,
metadata, mint and transfer events, exact balances, allowance use and
revocation, failure rollback, and supply conservation. They simulate
distribution and trading transfers locally. The launch verifier exercises
the actual pool integration. Independent review remains a pre-release step.
