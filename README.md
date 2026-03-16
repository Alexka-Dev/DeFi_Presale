# Advanced DeFi Presale Smart Contract

A high-performance, secure, and automated token sale system built with **Foundry**. This contract facilitates token acquisitions using **Stablecoins (USDT/USDC)** and **ETH**, featuring a dynamic multi-phase pricing engine and integrated **Chainlink** price feeds.

## 🚀 Key Features

- **Multi-Currency Support:** Native support for USDT, USDC, and ETH.
- **Dynamic Phase Management:** Automated 3-phase system. Transitions are triggered by either reaching token volume targets or specific timestamps.
- **Chainlink Oracle Integration:** Real-time ETH/USD price conversion with built-in safety checks for **Stale Data** and price freshness (< 25 hours).
- **Gas Optimized:** Simplified mathematical logic designed for low-cost execution on Layer 2 networks like Arbitrum or Polygon.
- **Enhanced Security:**
  - **Blacklist Management:** Ability to restrict specific addresses from participating.
  - **Emergency Withdraw:** Admin recovery for non-sale tokens or stuck funds.
  - **Claim Architecture:** Tokens are locked during the sale and claimable only after the global end time.
  - **Receiver Logic:** All funds are forwarded to a treasury wallet immediately, minimizing contract attack surfaces.

## 🛠 Tech Stack

- **Solidity:** 0.8.30
- **Framework:** Foundry (Forge)
- **Libraries:** OpenZeppelin (Ownable, SafeERC20)
- **Oracles:** Chainlink AggregatorV3

## 📋 Smart Contract Architecture

The contract follows a strict validation pipeline for every purchase:

1.  **State Validation:** Checks for blacklist status, start time, and end time.
2.  **Phase Update:** Before processing, it evaluates if a volume or time threshold has been crossed to jump to the next phase.
3.  **Price Fetching:** Retrieves the current phase price or fetches the ETH price via the Oracle.
4.  **CEI Pattern:** Implements the _Checks-Effects-Interactions_ pattern to prevent reentrancy and ensure state integrity.

### Installation & Setup

1. **Clone the Repository:**

```bash
git clone [https://github.com/Alexka-Dev/DeFi_Presale.git](https://github.com/your-username/presale-smart-contract.git)
cd presale
```

2. **Install Dependencies:**

```bash
forge install
```

3. **Compile:**

```bash
forge build
```

## 🧪 Testing Suite

This project maintains a robust testing suite covering 100% of the critical logic paths.

### Run Tests

```bash
forge test
```

**Developed by:** Alexka Lovera.
Role: Smart Contract & Blockchain Developer.
Focus: DeFi Security & Web3 Architecture.
