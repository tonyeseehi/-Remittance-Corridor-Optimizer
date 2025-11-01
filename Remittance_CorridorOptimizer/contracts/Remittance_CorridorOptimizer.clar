;; Remittance Corridor Optimizer
;; Optimizes international money transfers by routing through multiple liquidity pools

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-AMOUNT (err u101))
(define-constant ERR-INVALID-ROUTE (err u102))
(define-constant ERR-INSUFFICIENT-LIQUIDITY (err u103))
(define-constant ERR-TRANSFER-FAILED (err u104))
(define-constant ERR-POOL-EXISTS (err u105))
(define-constant ERR-POOL-NOT-FOUND (err u106))
(define-constant ERR-INVALID-RATE (err u107))
(define-constant ERR-SLIPPAGE-EXCEEDED (err u108))
(define-constant ERR-TRANSFER-NOT-FOUND (err u109))
(define-constant ERR-ALREADY-COMPLETED (err u110))

;; Basis points for fee calculations (10000 = 100%)
(define-constant BASIS-POINTS u10000)
(define-constant MAX-FEE-BPS u500) ;; 5% max fee

;; Data Variables
(define-data-var platform-fee-bps uint u50) ;; 0.5% platform fee
(define-data-var transfer-counter uint u0)

;; Liquidity Pool Structure
;; Represents a corridor between two currencies
(define-map liquidity-pools
  {
    from-currency: (string-ascii 10),
    to-currency: (string-ascii 10)
  }
  {
    liquidity: uint,
    exchange-rate: uint, ;; Rate in basis points (e.g., 100000 = 1.0 exchange rate)
    fee-bps: uint,
    provider: principal,
    total-volume: uint,
    active: bool,
    last-updated: uint
  }
)

;; Transfer Records
(define-map transfers
  uint ;; transfer-id
  {
    sender: principal,
    recipient: principal,
    from-currency: (string-ascii 10),
    to-currency: (string-ascii 10),
    amount-sent: uint,
    amount-received: uint,
    route: (list 5 (string-ascii 10)), ;; List of currencies in route
    total-fee: uint,
    status: (string-ascii 20), ;; "pending", "completed", "failed"
    timestamp: uint
  }
)

;; User Balances (for multi-currency support)
(define-map user-balances
  {
    user: principal,
    currency: (string-ascii 10)
  }
  uint
)

;; Provider Statistics
(define-map provider-stats
  principal
  {
    total-provided: uint,
    total-earned: uint,
    num-corridors: uint
  }
)

;; Read-only functions

(define-read-only (get-pool-info (from-currency (string-ascii 10)) (to-currency (string-ascii 10)))
  (map-get? liquidity-pools {from-currency: from-currency, to-currency: to-currency})
)

(define-read-only (get-transfer-info (transfer-id uint))
  (map-get? transfers transfer-id)
)

(define-read-only (get-user-balance (user principal) (currency (string-ascii 10)))
  (default-to u0 (map-get? user-balances {user: user, currency: currency}))
)

(define-read-only (get-provider-stats (provider principal))
  (map-get? provider-stats provider)
)

(define-read-only (calculate-output-amount (input-amount uint) (exchange-rate uint) (fee-bps uint))
  (let
    (
      (fee-amount (/ (* input-amount fee-bps) BASIS-POINTS))
      (amount-after-fee (- input-amount fee-amount))
      (output (/ (* amount-after-fee exchange-rate) BASIS-POINTS))
    )
    (ok {output: output, fee: fee-amount})
  )
)

(define-read-only (get-platform-fee)
  (var-get platform-fee-bps)
)

(define-read-only (estimate-route-cost 
  (amount uint)
  (route (list 5 (string-ascii 10))))
  (let
    (
      (route-length (len route))
    )
    (if (< route-length u2)
      (err ERR-INVALID-ROUTE)
      (ok (fold estimate-hop-cost 
        (unwrap-panic (as-max-len? (list-tail route) u4))
        {current-amount: amount, total-fee: u0, prev-currency: (unwrap-panic (element-at route u0)), success: true}))
    )
  )
)

;; Private helper for route estimation
(define-private (estimate-hop-cost 
  (currency (string-ascii 10))
  (state {current-amount: uint, total-fee: uint, prev-currency: (string-ascii 10), success: bool}))
  (if (get success state)
    (match (get-pool-info (get prev-currency state) currency)
      pool
      (let
        (
          (fee (/ (* (get current-amount state) (get fee-bps pool)) BASIS-POINTS))
          (amount-after-fee (- (get current-amount state) fee))
          (output (/ (* amount-after-fee (get exchange-rate pool)) BASIS-POINTS))
        )
        {
          current-amount: output,
          total-fee: (+ (get total-fee state) fee),
          prev-currency: currency,
          success: true
        }
      )
      {
        current-amount: u0,
        total-fee: u0,
        prev-currency: currency,
        success: false
      }
    )
    state
  )
)

;; Helper function to get list tail
(define-private (list-tail (items (list 5 (string-ascii 10))))
  (let ((len-items (len items)))
    (if (> len-items u0)
      (unwrap-panic (slice? items u1 len-items))
      (list)
    )
  )
)

;; Public functions

;; Create a new liquidity pool
(define-public (create-pool 
  (from-currency (string-ascii 10))
  (to-currency (string-ascii 10))
  (initial-liquidity uint)
  (exchange-rate uint)
  (fee-bps uint))
  (let
    (
      (pool-exists (is-some (get-pool-info from-currency to-currency)))
    )
    (asserts! (not pool-exists) ERR-POOL-EXISTS)
    (asserts! (> initial-liquidity u0) ERR-INVALID-AMOUNT)
    (asserts! (> exchange-rate u0) ERR-INVALID-RATE)
    (asserts! (<= fee-bps MAX-FEE-BPS) ERR-INVALID-RATE)
    
    ;; Store the pool
    (map-set liquidity-pools
      {from-currency: from-currency, to-currency: to-currency}
      {
        liquidity: initial-liquidity,
        exchange-rate: exchange-rate,
        fee-bps: fee-bps,
        provider: tx-sender,
        total-volume: u0,
        active: true,
        last-updated: burn-block-height ;; Using burn-block-height as timestamp proxy
      }
    )
    
    ;; Update provider stats
    (match (get-provider-stats tx-sender)
      stats
      (map-set provider-stats tx-sender
        {
          total-provided: (+ (get total-provided stats) initial-liquidity),
          total-earned: (get total-earned stats),
          num-corridors: (+ (get num-corridors stats) u1)
        }
      )
      (map-set provider-stats tx-sender
        {
          total-provided: initial-liquidity,
          total-earned: u0,
          num-corridors: u1
        }
      )
    )
    
    (ok true)
  )
)

;; Add liquidity to existing pool
(define-public (add-liquidity 
  (from-currency (string-ascii 10))
  (to-currency (string-ascii 10))
  (amount uint))
  (let
    (
      (pool (unwrap! (get-pool-info from-currency to-currency) ERR-POOL-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get provider pool)) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    (map-set liquidity-pools
      {from-currency: from-currency, to-currency: to-currency}
      (merge pool {
        liquidity: (+ (get liquidity pool) amount),
        last-updated: burn-block-height
      })
    )
    
    (ok true)
  )
)

;; Update exchange rate
(define-public (update-exchange-rate
  (from-currency (string-ascii 10))
  (to-currency (string-ascii 10))
  (new-rate uint))
  (let
    (
      (pool (unwrap! (get-pool-info from-currency to-currency) ERR-POOL-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get provider pool)) ERR-NOT-AUTHORIZED)
    (asserts! (> new-rate u0) ERR-INVALID-RATE)
    
    (map-set liquidity-pools
      {from-currency: from-currency, to-currency: to-currency}
      (merge pool {
        exchange-rate: new-rate,
        last-updated: burn-block-height
      })
    )
    
    (ok true)
  )
)

;; Execute a remittance transfer through direct route
(define-public (execute-transfer
  (from-currency (string-ascii 10))
  (to-currency (string-ascii 10))
  (amount uint)
  (recipient principal)
  (min-output uint)) ;; Slippage protection
  (let
    (
      (pool (unwrap! (get-pool-info from-currency to-currency) ERR-POOL-NOT-FOUND))
      (transfer-id (+ (var-get transfer-counter) u1))
      (calculation (unwrap! (calculate-output-amount amount (get exchange-rate pool) (get fee-bps pool)) ERR-INVALID-AMOUNT))
      (output (get output calculation))
      (fee (get fee calculation))
      (platform-fee (/ (* amount (var-get platform-fee-bps)) BASIS-POINTS))
      (total-fee (+ fee platform-fee))
    )
    (asserts! (get active pool) ERR-POOL-NOT-FOUND)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (>= (get liquidity pool) output) ERR-INSUFFICIENT-LIQUIDITY)
    (asserts! (>= output min-output) ERR-SLIPPAGE-EXCEEDED)
    
    ;; Update pool liquidity
    (map-set liquidity-pools
      {from-currency: from-currency, to-currency: to-currency}
      (merge pool {
        liquidity: (- (get liquidity pool) output),
        total-volume: (+ (get total-volume pool) amount),
        last-updated: burn-block-height
      })
    )
    
    ;; Record transfer
    (map-set transfers transfer-id
      {
        sender: tx-sender,
        recipient: recipient,
        from-currency: from-currency,
        to-currency: to-currency,
        amount-sent: amount,
        amount-received: output,
        route: (list from-currency to-currency),
        total-fee: total-fee,
        status: "completed",
        timestamp: burn-block-height
      }
    )
    
    ;; Update counter
    (var-set transfer-counter transfer-id)
    
    ;; Update provider earnings
    (match (get-provider-stats (get provider pool))
      stats
      (map-set provider-stats (get provider pool)
        (merge stats {total-earned: (+ (get total-earned stats) fee)})
      )
      true
    )
    
    (ok {transfer-id: transfer-id, output: output, fee: total-fee})
  )
)

;; Withdraw earnings for liquidity providers
(define-public (withdraw-earnings (amount uint))
  (let
    (
      (stats (unwrap! (get-provider-stats tx-sender) ERR-NOT-AUTHORIZED))
    )
    (asserts! (<= amount (get total-earned stats)) ERR-INVALID-AMOUNT)
    
    (map-set provider-stats tx-sender
      (merge stats {total-earned: (- (get total-earned stats) amount)})
    )
    
    (ok true)
  )
)

;; Admin: Update platform fee
(define-public (set-platform-fee (new-fee-bps uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-fee-bps MAX-FEE-BPS) ERR-INVALID-RATE)
    (var-set platform-fee-bps new-fee-bps)
    (ok true)
  )
)

;; Toggle pool active status
(define-public (toggle-pool-status
  (from-currency (string-ascii 10))
  (to-currency (string-ascii 10)))
  (let
    (
      (pool (unwrap! (get-pool-info from-currency to-currency) ERR-POOL-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get provider pool)) ERR-NOT-AUTHORIZED)
    
    (map-set liquidity-pools
      {from-currency: from-currency, to-currency: to-currency}
      (merge pool {active: (not (get active pool))})
    )
    
    (ok true)
  )
)