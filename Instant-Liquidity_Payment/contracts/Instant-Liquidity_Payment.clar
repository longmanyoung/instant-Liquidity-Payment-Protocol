;; Instant Liquidity Payment Protocol
;; A smart contract for providing instant liquidity for payments without block height dependency

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u1001))
(define-constant ERR_INSUFFICIENT_FUNDS (err u1002))
(define-constant ERR_POOL_NOT_EXISTS (err u1003))
(define-constant ERR_ALREADY_EXISTS (err u1004))
(define-constant ERR_INVALID_AMOUNT (err u1005))
(define-constant ERR_PAYMENT_NOT_FOUND (err u1006))
(define-constant ERR_PAYMENT_EXPIRED (err u1007))
(define-constant ERR_PAYMENT_COMPLETED (err u1008))
(define-constant ERR_INSUFFICIENT_LIQUIDITY (err u1009))

;; Data Variables
(define-data-var protocol-fee-rate uint u250) ;; 2.5% in basis points
(define-data-var min-liquidity-amount uint u1000000) ;; 1 STX minimum
(define-data-var payment-timeout uint u144) ;; ~24 hours in blocks (estimated)

;; Data Maps
(define-map liquidity-pools 
  { token: principal }
  { 
    total-liquidity: uint,
    provider-count: uint,
    fee-collected: uint,
    active: bool
  }
)

(define-map liquidity-providers
  { provider: principal, token: principal }
  {
    amount: uint,
    rewards-earned: uint,
    joined-at: uint
  }
)

(define-map instant-payments
  { payment-id: uint }
  {
    sender: principal,
    recipient: principal,
    token: principal,
    amount: uint,
    fee: uint,
    status: (string-ascii 20),
    created-at: uint,
    expires-at: uint,
    liquidity-provider: (optional principal)
  }
)

(define-map user-payment-counts
  { user: principal }
  { count: uint }
)

;; Data variable for payment ID counter
(define-data-var next-payment-id uint u1)

;; Private Functions

;; Calculate fee for payment
(define-private (calculate-fee (amount uint))
  (/ (* amount (var-get protocol-fee-rate)) u10000)
)

;; Get current timestamp (using stacks-block-height as proxy for time)
(define-private (get-current-time)
  stacks-block-height
)

;; Generate unique payment ID
(define-private (generate-payment-id (sender principal))
  (let 
    (
      (current-count (default-to u0 (get count (map-get? user-payment-counts { user: sender }))))
      (new-count (+ current-count u1))
    )
    (map-set user-payment-counts { user: sender } { count: new-count })
    (+ (* (len (unwrap-panic (to-consensus-buff? sender))) u1000000) new-count)
  )
)

;; Find available liquidity provider
(define-private (find-liquidity-provider (token principal) (required-amount uint))
  (let
    (
      (pool-data (unwrap! (map-get? liquidity-pools { token: token }) none))
      (total-liquidity (get total-liquidity pool-data))
    )
    (if (>= total-liquidity required-amount)
        (some CONTRACT_OWNER) ;; Simplified: return contract as provider
        none
    )
  )
)

;; Public Functions

;; Initialize liquidity pool for a token
(define-public (create-liquidity-pool (token principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? liquidity-pools { token: token })) ERR_ALREADY_EXISTS)
    
    (map-set liquidity-pools 
      { token: token }
      {
        total-liquidity: u0,
        provider-count: u0,
        fee-collected: u0,
        active: true
      }
    )
    (ok true)
  )
)

;; Add liquidity to pool
(define-public (add-liquidity (token principal) (amount uint))
  (let
    (
      (current-time (get-current-time))
      (pool-data (unwrap! (map-get? liquidity-pools { token: token }) ERR_POOL_NOT_EXISTS))
      (current-provider-data (default-to 
        { amount: u0, rewards-earned: u0, joined-at: current-time }
        (map-get? liquidity-providers { provider: tx-sender, token: token })
      ))
    )
    (asserts! (>= amount (var-get min-liquidity-amount)) ERR_INVALID_AMOUNT)
    (asserts! (get active pool-data) ERR_POOL_NOT_EXISTS)
    
    ;; Transfer tokens to contract (for STX, use stx-transfer?)
    (try! (if (is-eq token .token)
        (stx-transfer? amount tx-sender (as-contract tx-sender))
        ;; For other tokens, implement token transfer logic
        (ok true)
    ))
    
    ;; Update pool data
    (map-set liquidity-pools
      { token: token }
      (merge pool-data {
        total-liquidity: (+ (get total-liquidity pool-data) amount),
        provider-count: (if (is-eq (get amount current-provider-data) u0) 
                           (+ (get provider-count pool-data) u1)
                           (get provider-count pool-data))
      })
    )
    
    ;; Update provider data
    (map-set liquidity-providers
      { provider: tx-sender, token: token }
      (merge current-provider-data {
        amount: (+ (get amount current-provider-data) amount),
        joined-at: (if (is-eq (get amount current-provider-data) u0) current-time (get joined-at current-provider-data))
      })
    )
    
    (ok amount)
  )
)

;; Remove liquidity from pool
(define-public (remove-liquidity (token principal) (amount uint))
  (let
    (
      (pool-data (unwrap! (map-get? liquidity-pools { token: token }) ERR_POOL_NOT_EXISTS))
      (provider-data (unwrap! (map-get? liquidity-providers { provider: tx-sender, token: token }) ERR_INSUFFICIENT_FUNDS))
    )
    (asserts! (<= amount (get amount provider-data)) ERR_INSUFFICIENT_FUNDS)
    (asserts! (<= amount (get total-liquidity pool-data)) ERR_INSUFFICIENT_LIQUIDITY)
    
    ;; Transfer tokens back to provider
    (try! (if (is-eq token .token)
        (as-contract (stx-transfer? amount tx-sender tx-sender))
        ;; For other tokens, implement token transfer logic
        (ok true)
    ))
    
    ;; Update pool data
    (map-set liquidity-pools
      { token: token }
      (merge pool-data {
        total-liquidity: (- (get total-liquidity pool-data) amount),
        provider-count: (if (is-eq amount (get amount provider-data))
                           (- (get provider-count pool-data) u1)
                           (get provider-count pool-data))
      })
    )
    
    ;; Update provider data
    (if (is-eq amount (get amount provider-data))
        (map-delete liquidity-providers { provider: tx-sender, token: token })
        (map-set liquidity-providers
          { provider: tx-sender, token: token }
          (merge provider-data { amount: (- (get amount provider-data) amount) })
        )
    )
    
    (ok amount)
  )
)

;; Create instant payment
(define-public (create-instant-payment (recipient principal) (token principal) (amount uint))
  (let
    (
      (current-time (get-current-time))
      (payment-id (generate-payment-id tx-sender))
      (fee (calculate-fee amount))
      (total-required (+ amount fee))
      (expires-at (+ current-time (var-get payment-timeout)))
      (liquidity-provider (find-liquidity-provider token total-required))
    )
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (is-some liquidity-provider) ERR_INSUFFICIENT_LIQUIDITY)
    
    ;; Transfer payment + fee from sender to contract
    (try! (if (is-eq token .token)
        (stx-transfer? total-required tx-sender (as-contract tx-sender))
        ;; For other tokens, implement token transfer logic
        (ok true)
    ))
    
    ;; Create payment record
    (map-set instant-payments
      { payment-id: payment-id }
      {
        sender: tx-sender,
        recipient: recipient,
        token: token,
        amount: amount,
        fee: fee,
        status: "pending",
        created-at: current-time,
        expires-at: expires-at,
        liquidity-provider: liquidity-provider
      }
    )
    
    (ok payment-id)
  )
)

;; Execute instant payment
(define-public (execute-payment (payment-id uint))
  (let
    (
      (payment-data (unwrap! (map-get? instant-payments { payment-id: payment-id }) ERR_PAYMENT_NOT_FOUND))
      (current-time (get-current-time))
    )
    (asserts! (< current-time (get expires-at payment-data)) ERR_PAYMENT_EXPIRED)
    (asserts! (is-eq (get status payment-data) "pending") ERR_PAYMENT_COMPLETED)
    
    ;; Transfer amount to recipient
    (try! (if (is-eq (get token payment-data) .token)
        (as-contract (stx-transfer? (get amount payment-data) tx-sender (get recipient payment-data)))
        ;; For other tokens, implement token transfer logic
        (ok true)
    ))
    
    ;; Update payment status
    (map-set instant-payments
      { payment-id: payment-id }
      (merge payment-data { status: "completed" })
    )
    
    ;; Update pool fees
    (let
      (
        (pool-data (unwrap! (map-get? liquidity-pools { token: (get token payment-data) }) ERR_POOL_NOT_EXISTS))
      )
      (map-set liquidity-pools
        { token: (get token payment-data) }
        (merge pool-data { 
          fee-collected: (+ (get fee-collected pool-data) (get fee payment-data))
        })
      )
    )
    
    (ok true)
  )
)

;; Cancel expired payment
(define-public (cancel-expired-payment (payment-id uint))
  (let
    (
      (payment-data (unwrap! (map-get? instant-payments { payment-id: payment-id }) ERR_PAYMENT_NOT_FOUND))
      (current-time (get-current-time))
    )
    (asserts! (>= current-time (get expires-at payment-data)) ERR_PAYMENT_EXPIRED)
    (asserts! (is-eq (get status payment-data) "pending") ERR_PAYMENT_COMPLETED)
    (asserts! (or (is-eq tx-sender (get sender payment-data)) (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    
    ;; Refund to sender
    (try! (if (is-eq (get token payment-data) .token)
        (as-contract (stx-transfer? (+ (get amount payment-data) (get fee payment-data)) tx-sender (get sender payment-data)))
        ;; For other tokens, implement token transfer logic
        (ok true)
    ))
    
    ;; Update payment status
    (map-set instant-payments
      { payment-id: payment-id }
      (merge payment-data { status: "cancelled" })
    )
    
    (ok true)
  )
)

;; Read-only functions

;; Get pool information
(define-read-only (get-pool-info (token principal))
  (map-get? liquidity-pools { token: token })
)

;; Get provider information
(define-read-only (get-provider-info (provider principal) (token principal))
  (map-get? liquidity-providers { provider: provider, token: token })
)

;; Get payment information
(define-read-only (get-payment-info (payment-id uint))
  (map-get? instant-payments { payment-id: payment-id })
)

;; Get protocol settings
(define-read-only (get-protocol-settings)
  {
    fee-rate: (var-get protocol-fee-rate),
    min-liquidity: (var-get min-liquidity-amount),
    payment-timeout: (var-get payment-timeout)
  }
)

;; Admin functions

;; Update protocol fee rate
(define-public (set-protocol-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= new-rate u1000) ERR_INVALID_AMOUNT) ;; Max 10%
    (var-set protocol-fee-rate new-rate)
    (ok true)
  )
)

;; Update minimum liquidity amount
(define-public (set-min-liquidity-amount (new-amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set min-liquidity-amount new-amount)
    (ok true)
  )
)

;; Update payment timeout
(define-public (set-payment-timeout (new-timeout uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set payment-timeout new-timeout)
    (ok true)
  )
)