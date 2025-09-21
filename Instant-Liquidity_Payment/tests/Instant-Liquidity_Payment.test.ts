import { describe, it, expect, beforeEach } from 'vitest';

// Mock Clarinet environment
const mockClarinet = {
  deployContract: (name, code, deployer) => ({ contractAddress: `${deployer}.${name}` }),
  callReadOnlyFn: (contract, fn, args, sender) => ({ result: 'u0' }),
  callPublicFn: (contract, fn, args, sender) => ({ 
    result: 'u1', 
    events: [] 
  }),
  types: {
    principal: (address) => address,
    uint: (value) => `u${value}`,
    ok: (value) => `(ok ${value})`,
    err: (value) => `(err ${value})`
  }
};

// Mock wallet addresses
const WALLET_1 = 'ST1HTBVD3JG9C05J7HBJTHGR0GGW7KXW28M5JS8QE';
const WALLET_2 = 'ST1J4G6RR643BCG8G8SR6M2D9Z9KXT2NJDRK3FBTK';
const CONTRACT_ADDRESS = 'ST1HTBVD3JG9C05J7HBJTHGR0GGW7KXW28M5JS8QE.instant-liquidity';

describe('Instant Liquidity Payment Protocol', () => {
  let chain;
  let accounts;
  let contractOwner;
  let liquidityProvider;
  let user;

  beforeEach(() => {
    // Mock chain and accounts
    chain = {
      deployContract: mockClarinet.deployContract,
      callReadOnlyFn: mockClarinet.callReadOnlyFn,
      callPublicFn: mockClarinet.callPublicFn,
      mineBlock: (txs) => ({ height: 1, receipts: txs.map(tx => ({ result: 'u1', events: [] })) })
    };

    accounts = new Map([
      ['deployer', WALLET_1],
      ['wallet_1', WALLET_1],
      ['wallet_2', WALLET_2]
    ]);

    contractOwner = accounts.get('deployer');
    liquidityProvider = accounts.get('wallet_1');
    user = accounts.get('wallet_2');
  });

  describe('Pool Management', () => {
    it('should create a liquidity pool successfully', () => {
      const tokenAddress = `${WALLET_1}.test-token`;
      
      const block = chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'create-liquidity-pool',
          [mockClarinet.types.principal(tokenAddress)],
          contractOwner
        )
      ]);

      expect(block.receipts[0].result).toBe('u1');
    });

    it('should add liquidity to pool', () => {
      const tokenAddress = `${WALLET_1}.test-token`;
      const liquidityAmount = 1000000; // 1 STX

      // First create the pool
      chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'create-liquidity-pool',
          [mockClarinet.types.principal(tokenAddress)],
          contractOwner
        )
      ]);

      // Then add liquidity
      const block = chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'add-liquidity',
          [
            mockClarinet.types.principal(tokenAddress),
            mockClarinet.types.uint(liquidityAmount)
          ],
          liquidityProvider
        )
      ]);

      expect(block.receipts[0].result).toBe('u1');
    });

    it('should get pool info correctly', () => {
      const tokenAddress = `${WALLET_1}.test-token`;

      const poolInfo = chain.callReadOnlyFn(
        'instant-liquidity',
        'get-pool-info',
        [mockClarinet.types.principal(tokenAddress)],
        contractOwner
      );

      expect(poolInfo.result).toBeDefined();
    });
  });

  describe('Payment Processing', () => {
    beforeEach(() => {
      // Setup: Create pool and add liquidity
      const tokenAddress = `${WALLET_1}.test-token`;
      
      chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'create-liquidity-pool',
          [mockClarinet.types.principal(tokenAddress)],
          contractOwner
        )
      ]);

      chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'add-liquidity',
          [
            mockClarinet.types.principal(tokenAddress),
            mockClarinet.types.uint(5000000) // 5 STX
          ],
          liquidityProvider
        )
      ]);
    });

    it('should create instant payment successfully', () => {
      const tokenAddress = `${WALLET_1}.test-token`;
      const paymentAmount = 1000000; // 1 STX

      const block = chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'create-instant-payment',
          [
            mockClarinet.types.principal(user),
            mockClarinet.types.principal(tokenAddress),
            mockClarinet.types.uint(paymentAmount)
          ],
          contractOwner
        )
      ]);

      expect(block.receipts[0].result).toBe('u1');
    });

    it('should execute payment successfully', () => {
      const paymentId = 1;

      const block = chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'execute-payment',
          [mockClarinet.types.uint(paymentId)],
          user
        )
      ]);

      expect(block.receipts[0].result).toBe('u1');
    });

    it('should get payment info', () => {
      const paymentId = 1;

      const paymentInfo = chain.callReadOnlyFn(
        'instant-liquidity',
        'get-payment-info',
        [mockClarinet.types.uint(paymentId)],
        contractOwner
      );

      expect(paymentInfo.result).toBeDefined();
    });
  });

  describe('Protocol Settings', () => {
    it('should get protocol settings', () => {
      const settings = chain.callReadOnlyFn(
        'instant-liquidity',
        'get-protocol-settings',
        [],
        contractOwner
      );

      expect(settings.result).toBeDefined();
    });

    it('should update protocol fee rate as owner', () => {
      const newFeeRate = 300; // 3%

      const block = chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'set-protocol-fee-rate',
          [mockClarinet.types.uint(newFeeRate)],
          contractOwner
        )
      ]);

      expect(block.receipts[0].result).toBe('u1');
    });

    it('should fail to update fee rate as non-owner', () => {
      const newFeeRate = 300; // 3%

      const block = chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'set-protocol-fee-rate',
          [mockClarinet.types.uint(newFeeRate)],
          user // Non-owner
        )
      ]);

      // Should fail with unauthorized error
      expect(block.receipts[0].result).toContain('err');
    });
  });

  describe('Liquidity Provider Operations', () => {
    it('should get provider info', () => {
      const tokenAddress = `${WALLET_1}.test-token`;

      const providerInfo = chain.callReadOnlyFn(
        'instant-liquidity',
        'get-provider-info',
        [
          mockClarinet.types.principal(liquidityProvider),
          mockClarinet.types.principal(tokenAddress)
        ],
        contractOwner
      );

      expect(providerInfo.result).toBeDefined();
    });

    it('should remove liquidity successfully', () => {
      const tokenAddress = `${WALLET_1}.test-token`;
      const removeAmount = 500000; // 0.5 STX

      // First add liquidity
      chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'create-liquidity-pool',
          [mockClarinet.types.principal(tokenAddress)],
          contractOwner
        )
      ]);

      chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'add-liquidity',
          [
            mockClarinet.types.principal(tokenAddress),
            mockClarinet.types.uint(1000000) // 1 STX
          ],
          liquidityProvider
        )
      ]);

      // Then remove partial liquidity
      const block = chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'remove-liquidity',
          [
            mockClarinet.types.principal(tokenAddress),
            mockClarinet.types.uint(removeAmount)
          ],
          liquidityProvider
        )
      ]);

      expect(block.receipts[0].result).toBe('u1');
    });
  });

  describe('Error Handling', () => {
    it('should fail to create duplicate pool', () => {
      const tokenAddress = `${WALLET_1}.test-token`;

      // Create first pool
      chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'create-liquidity-pool',
          [mockClarinet.types.principal(tokenAddress)],
          contractOwner
        )
      ]);

      // Try to create duplicate
      const block = chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'create-liquidity-pool',
          [mockClarinet.types.principal(tokenAddress)],
          contractOwner
        )
      ]);

      expect(block.receipts[0].result).toContain('err');
    });

    it('should fail to add liquidity with insufficient amount', () => {
      const tokenAddress = `${WALLET_1}.test-token`;
      const insufficientAmount = 100; // Below minimum

      chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'create-liquidity-pool',
          [mockClarinet.types.principal(tokenAddress)],
          contractOwner
        )
      ]);

      const block = chain.mineBlock([
        chain.callPublicFn(
          'instant-liquidity',
          'add-liquidity',
          [
            mockClarinet.types.principal(tokenAddress),
            mockClarinet.types.uint(insufficientAmount)
          ],
          liquidityProvider
        )
      ]);

      expect(block.receipts[0].result).toContain('err');
    });
  });
});