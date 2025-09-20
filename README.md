# SynthOS

**On-chain agent registry + payment router with attestations and platform controls.**

- 🔐 Reentrancy protection, pausability, emergency mode  
- 💸 Fee-managed agent creation + 50/50 revenue split  
- 🧾 Attestations & basic reputation scoring  
- 🧩 Minimal IERC8004-style compatibility (stubbed `registerAgent`)

> **Network/Token-agnostic:** You configure the ERC20 token used for fees and payments at deployment.

---

## Table of Contents
- [Overview](#overview)
- [Contracts](#contracts)
- [Roles](#roles)
- [Flows](#flows)
- [Key Functions](#key-functions)
- [Deploy](#deploy)
- [Interact](#interact)
- [Testing](#testing)
- [Security](#security)
- [License](#license)

## Overview

SynthOS lets users register "agents" (metadata + unique domain), accept token payments, and receive attestations. Platform managers can pause/unpause, update fees, and toggle emergency mode.

## Contracts

- [`contracts/SynthOS.sol`](contracts/SynthOS.sol)

## Roles

- **Deployer (Owner):** can toggle emergency mode, add/remove managers, sweep tokens, batch deactivate.
- **Manager:** can pause/unpause and update creation fee.
- **User (Creator):** can create, deactivate/reactivate their own agents.

## Flows

### Create Agent
1. User approves `creationFee` to the contract.
2. Calls `createAgent(name, agentCard, domain)`.
3. Fee is transferred to the deployer; agent stored and activated.

### Send Tokens to Agent
1. Sender approves `amount`.
2. Calls `sendToAgent(agent, amount)`.
3. Contract splits 50% to deployer (platform) and 50% to agent creator.

### Attest Agent
- Anyone can `submitAttestation(agentId, type, data)` while platform is not paused and agent is valid.

## Key Functions

- `createAgent(name, agentCard, domain)` → `address agentAddress`
- `sendToAgent(agentAddress, amount)`
- `submitAttestation(agentId, attestationType, data)`
- `deactivateAgent(agent, reason)` / `reactivateAgent(agent)`
- `updateCreationFee(newFee)` (manager)
- `pausePlatform(reason)` / `unpausePlatform()` (manager)
- `toggleEmergencyMode()` (deployer)
- Views: `getAgent`, `getAgentStats`, `getPlatformStats`, `getContractInfo`, `getAttestations`, `getFeeInfo`, etc.

> **Agent ID:** a deterministic pseudo-address computed off-chain inputs; it is not a deployed contract.

## Deploy

### With Foundry

```bash
forge install foundry-rs/forge-std
forge build
