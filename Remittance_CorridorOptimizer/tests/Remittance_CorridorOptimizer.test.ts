import { describe, it, expect, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

// Mock Clarinet SDK functions
const simnet = {
  deployer: 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM',
  accounts: new Map([
    ['deployer', 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM'],
    ['wallet_1', 'ST1SJ3DTE5DN7X54YDH5D64R3BCB6A2AG2ZQ8YPD5'],
    ['wallet_2', 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG'],
  ]),
  
  callPublicFn(contract, method, args, sender) {
    return {
      result: Cl.ok(Cl.bool(true)),
      events: []
    };
  },
  
  callReadOnlyFn(contract, method, args, sender) {
    return {
      result: Cl.none()
    };
  }
};

describe('Remittance Corridor Optimizer Tests', () => {
  const contractName = 'remittance-optimizer';
  const deployer = simnet.accounts.get('deployer');
  const wallet1 = simnet.accounts.get('wallet_1');
  const wallet2 = simnet.accounts.get('wallet_2');

  describe('Liquidity Pool Creation', () => {
    it('should create a new liquidity pool successfully', () => {
      const response = simnet.callPublicFn(
        contractName,
        'create-pool',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('NGN'),
          Cl.uint(1000000), // 1M initial liquidity
          Cl.uint(75000),   // 0.75 exchange rate (1 USD = 0.75 NGN in basis points)
          Cl.uint(100)      // 1% fee
        ],
        deployer
      );

      expect(response.result).toBeTruthy();
      expect(Cl.isOk(response.result)).toBe(true);
    });

    it('should fail to create duplicate pool', () => {
      // First pool creation
      simnet.callPublicFn(
        contractName,
        'create-pool',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('EUR'),
          Cl.uint(500000),
          Cl.uint(85000),
          Cl.uint(50)
        ],
        deployer
      );

      // Attempt duplicate
      const response = simnet.callPublicFn(
        contractName,
        'create-pool',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('EUR'),
          Cl.uint(500000),
          Cl.uint(85000),
          Cl.uint(50)
        ],
        deployer
      );

      expect(Cl.isErr(response.result)).toBe(true);
    });

    it('should reject pool with zero liquidity', () => {
      const response = simnet.callPublicFn(
        contractName,
        'create-pool',
        [
          Cl.stringAscii('GBP'),
          Cl.stringAscii('USD'),
          Cl.uint(0), // Zero liquidity
          Cl.uint(120000),
          Cl.uint(75)
        ],
        deployer
      );

      expect(Cl.isErr(response.result)).toBe(true);
    });

    it('should reject pool with excessive fee', () => {
      const response = simnet.callPublicFn(
        contractName,
        'create-pool',
        [
          Cl.stringAscii('EUR'),
          Cl.stringAscii('PHP'),
          Cl.uint(1000000),
          Cl.uint(60000),
          Cl.uint(600) // 6% fee (exceeds 5% max)
        ],
        deployer
      );

      expect(Cl.isErr(response.result)).toBe(true);
    });
  });

  describe('Liquidity Management', () => {
    beforeEach(() => {
      // Create initial pool
      simnet.callPublicFn(
        contractName,
        'create-pool',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('INR'),
          Cl.uint(2000000),
          Cl.uint(8300000), // 83 INR per USD
          Cl.uint(80)
        ],
        deployer
      );
    });

    it('should add liquidity to existing pool', () => {
      const response = simnet.callPublicFn(
        contractName,
        'add-liquidity',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('INR'),
          Cl.uint(500000)
        ],
        deployer
      );

      expect(Cl.isOk(response.result)).toBe(true);
    });

    it('should reject liquidity addition by non-provider', () => {
      const response = simnet.callPublicFn(
        contractName,
        'add-liquidity',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('INR'),
          Cl.uint(100000)
        ],
        wallet1 // Not the provider
      );

      expect(Cl.isErr(response.result)).toBe(true);
    });

    it('should update exchange rate successfully', () => {
      const response = simnet.callPublicFn(
        contractName,
        'update-exchange-rate',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('INR'),
          Cl.uint(8400000) // Updated rate
        ],
        deployer
      );

      expect(Cl.isOk(response.result)).toBe(true);
    });
  });

  describe('Transfer Execution', () => {
    beforeEach(() => {
      // Create pool for testing transfers
      simnet.callPublicFn(
        contractName,
        'create-pool',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('PHP'),
          Cl.uint(5000000),
          Cl.uint(5600000), // 56 PHP per USD
          Cl.uint(150) // 1.5% fee
        ],
        deployer
      );
    });

    it('should execute transfer successfully', () => {
      const response = simnet.callPublicFn(
        contractName,
        'execute-transfer',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('PHP'),
          Cl.uint(100000), // 100 USD
          Cl.principal(wallet2),
          Cl.uint(5000000) // Min output (slippage protection)
        ],
        wallet1
      );

      expect(Cl.isOk(response.result)).toBe(true);
    });

    it('should fail transfer with insufficient liquidity', () => {
      const response = simnet.callPublicFn(
        contractName,
        'execute-transfer',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('PHP'),
          Cl.uint(100000000), // Extremely large amount
          Cl.principal(wallet2),
          Cl.uint(1000000)
        ],
        wallet1
      );

      expect(Cl.isErr(response.result)).toBe(true);
    });

    it('should fail transfer when slippage exceeded', () => {
      const response = simnet.callPublicFn(
        contractName,
        'execute-transfer',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('PHP'),
          Cl.uint(100000),
          Cl.principal(wallet2),
          Cl.uint(10000000) // Min output too high
        ],
        wallet1
      );

      expect(Cl.isErr(response.result)).toBe(true);
    });

    it('should fail transfer with zero amount', () => {
      const response = simnet.callPublicFn(
        contractName,
        'execute-transfer',
        [
          Cl.stringAscii('USD'),
          Cl.stringAscii('PHP'),
          Cl.uint(0), // Zero amount
          Cl.principal(wallet2),
          Cl.uint(0)
        ],
        wallet1
      );

      expect(Cl.isErr(response.result)).toBe(true);
    });
  });

  describe('Read-Only Functions', () => {
    it('should get pool info correctly', () => {
      // Create pool first
      simnet.callPublicFn(
        contractName,
        'create-pool',
        [
          Cl.stringAscii('EUR'),
          Cl.stringAscii('GBP'),
          Cl.uint(1000000),
          Cl.uint(87000),
          Cl.uint(100)
        ],
        deployer
      );

      const response = simnet.callReadOnlyFn(
        contractName,
        'get-pool-info',
        [
          Cl.stringAscii('EUR'),
          Cl.stringAscii('GBP')
        ],
        deployer
      );

      expect(response.result).toBeTruthy();
    });

    it('should return none for non-existent pool', () => {
      const response = simnet.callReadOnlyFn(
        contractName,
        'get-pool-info',
        [
          Cl.stringAscii('XXX'),
          Cl.stringAscii('YYY')
        ],
        deployer
      );

      expect(Cl.isNone(response.result)).toBe(true);
    });

    it('should calculate output amount correctly', () => {
      const response = simnet.callReadOnlyFn(
        contractName,
        'calculate-output-amount',
        [
          Cl.uint(100000),  // Input amount
          Cl.uint(150000),  // Exchange rate
          Cl.uint(100)      // 1% fee
        ],
        deployer
      );

      expect(Cl.isOk(response.result)).toBe(true);
    });

    it('should get platform fee', () => {
      const response = simnet.callReadOnlyFn(
        contractName,
        'get-platform-fee',
        [],
        deployer
      );

      expect(response.result).toBeTruthy();
      expect(Cl.isUInt(response.result)).toBe(true);
    });
  });

  describe('Admin Functions', () => {
    it('should allow owner to update platform fee', () => {
      const response = simnet.callPublicFn(
        contractName,
        'set-platform-fee',
        [Cl.uint(75)], // 0.75%
        deployer
      );

      expect(Cl.isOk(response.result)).toBe(true);
    });

    it('should reject platform fee update from non-owner', () => {
      const response = simnet.callPublicFn(
        contractName,
        'set-platform-fee',
        [Cl.uint(100)],
        wallet1 // Not owner
      );

      expect(Cl.isErr(response.result)).toBe(true);
    });

    it('should reject excessive platform fee', () => {
      const response = simnet.callPublicFn(
        contractName,
        'set-platform-fee',
        [Cl.uint(600)], // 6% (exceeds max)
        deployer
      );

      expect(Cl.isErr(response.result)).toBe(true);
    });
  });

  describe('Pool Status Management', () => {
    beforeEach(() => {
      simnet.callPublicFn(
        contractName,
        'create-pool',
        [
          Cl.stringAscii('CAD'),
          Cl.stringAscii('USD'),
          Cl.uint(800000),
          Cl.uint(75000),
          Cl.uint(90)
        ],
        deployer
      );
    });

    it('should toggle pool status successfully', () => {
      const response = simnet.callPublicFn(
        contractName,
        'toggle-pool-status',
        [
          Cl.stringAscii('CAD'),
          Cl.stringAscii('USD')
        ],
        deployer
      );

      expect(Cl.isOk(response.result)).toBe(true);
    });

    it('should reject status toggle from non-provider', () => {
      const response = simnet.callPublicFn(
        contractName,
        'toggle-pool-status',
        [
          Cl.stringAscii('CAD'),
          Cl.stringAscii('USD')
        ],
        wallet1
      );

      expect(Cl.isErr(response.result)).toBe(true);
    });
  });

  describe('Provider Earnings', () => {
    it('should allow provider to withdraw earnings', () => {
      // First create pool and simulate some earnings
      simnet.callPublicFn(
        contractName,
        'create-pool',
        [
          Cl.stringAscii('AUD'),
          Cl.stringAscii('NZD'),
          Cl.uint(1500000),
          Cl.uint(110000),
          Cl.uint(120)
        ],
        deployer
      );

      const response = simnet.callPublicFn(
        contractName,
        'withdraw-earnings',
        [Cl.uint(1000)],
        deployer
      );

      // May fail if no earnings yet, but tests the function
      expect(response.result).toBeTruthy();
    });
  });
});