;; Marketplace Coordinator Contract
;; Facilitates trading, price discovery, and transaction execution

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_ORDER_NOT_FOUND (err u201))
(define-constant ERR_INSUFFICIENT_CREDITS (err u202))
(define-constant ERR_INSUFFICIENT_FUNDS (err u203))
(define-constant ERR_INVALID_PRICE (err u204))
(define-constant ERR_INVALID_AMOUNT (err u205))
(define-constant ERR_ORDER_ALREADY_FILLED (err u206))
(define-constant ERR_SELF_TRADE (err u207))
(define-constant ERR_INVALID_ORDER_TYPE (err u208))
(define-constant ERR_TRANSFER_FAILED (err u209))
(define-constant ERR_MARKETPLACE_PAUSED (err u210))
(define-constant ERR_INVALID_FEE (err u211))

;; Contract deployer
(define-constant CONTRACT_OWNER tx-sender)

;; Trading fee (basis points, e.g., 50 = 0.5%)
(define-constant TRADING_FEE u50)

;; Data Variables
(define-data-var next-order-id uint u1)
(define-data-var marketplace-paused bool false)
(define-data-var total-volume uint u0)
(define-data-var total-trades uint u0)
(define-data-var accumulated-fees uint u0)

;; Data Structures
(define-map market-orders
  uint
  {
    seller: principal,
    credit-id: uint,
    amount: uint,
    price-per-credit: uint,
    order-type: (string-ascii 8), ;; "sell" or "buy"
    created-at: uint,
    filled: bool,
    filled-at: (optional uint),
    buyer: (optional principal),
    total-value: uint,
    fees-paid: uint
  }
)

(define-map buy-orders
  uint
  {
    buyer: principal,
    desired-amount: uint,
    max-price-per-credit: uint,
    project-filter: (optional (string-ascii 64)),
    vintage-filter: (optional uint),
    created-at: uint,
    filled: bool,
    filled-at: (optional uint),
    matched-credit-id: (optional uint),
    total-value: uint,
    fees-paid: uint
  }
)

(define-map user-orders
  principal
  (list 50 uint)
)

(define-map price-history
  uint ;; timestamp (block height)
  {
    average-price: uint,
    volume: uint,
    trades: uint
  }
)

(define-map trading-statistics
  (string-ascii 64) ;; project-id or "global"
  {
    total-volume: uint,
    total-trades: uint,
    last-price: uint,
    high-price: uint,
    low-price: uint,
    last-updated: uint
  }
)

(define-map user-balances
  principal
  uint ;; STX balance held for trading
)

;; Authorization Functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT_OWNER)
)

(define-private (is-marketplace-active)
  (not (var-get marketplace-paused))
)

;; Read Functions
(define-read-only (get-market-order (order-id uint))
  (map-get? market-orders order-id)
)

(define-read-only (get-buy-order (order-id uint))
  (map-get? buy-orders order-id)
)

(define-read-only (get-user-orders (user principal))
  (default-to (list) (map-get? user-orders user))
)

(define-read-only (get-price-history (timestamp uint))
  (map-get? price-history timestamp)
)

(define-read-only (get-trading-statistics (project-id (string-ascii 64)))
  (map-get? trading-statistics project-id)
)

(define-read-only (get-global-statistics)
  (map-get? trading-statistics "global")
)

(define-read-only (get-marketplace-status)
  {
    paused: (var-get marketplace-paused),
    total-volume: (var-get total-volume),
    total-trades: (var-get total-trades),
    accumulated-fees: (var-get accumulated-fees),
    next-order-id: (var-get next-order-id)
  }
)

(define-read-only (get-user-trading-balance (user principal))
  (default-to u0 (map-get? user-balances user))
)

(define-read-only (calculate-trading-fee (amount uint))
  (/ (* amount TRADING_FEE) u10000)
)

;; Balance Management Functions
(define-public (deposit-trading-balance)
  (let 
    (
      (current-balance (get-user-trading-balance tx-sender))
      (deposit-amount (stx-get-balance tx-sender))
    )
    (asserts! (> deposit-amount u0) ERR_INVALID_AMOUNT)
    (try! (stx-transfer? deposit-amount tx-sender (as-contract tx-sender)))
    (map-set user-balances tx-sender (+ current-balance deposit-amount))
    (ok deposit-amount)
  )
)

(define-public (withdraw-trading-balance (amount uint))
  (let 
    (
      (current-balance (get-user-trading-balance tx-sender))
    )
    (asserts! (<= amount current-balance) ERR_INSUFFICIENT_FUNDS)
    (map-set user-balances tx-sender (- current-balance amount))
    (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
    (ok amount)
  )
)

;; Order Creation Functions
(define-public (create-sell-order 
    (credit-id uint)
    (amount uint)
    (price-per-credit uint)
  )
  (let 
    (
      (order-id (var-get next-order-id))
      (current-user-orders (get-user-orders tx-sender))
      (total-value (* amount price-per-credit))
      (fees (calculate-trading-fee total-value))
    )
    (asserts! (is-marketplace-active) ERR_MARKETPLACE_PAUSED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (> price-per-credit u0) ERR_INVALID_PRICE)
    
    ;; Note: In a real implementation, we would verify credit ownership
    ;; through cross-contract calls to the carbon credit registry
    
    (map-set market-orders order-id
      {
        seller: tx-sender,
        credit-id: credit-id,
        amount: amount,
        price-per-credit: price-per-credit,
        order-type: "sell",
        created-at: block-height,
        filled: false,
        filled-at: none,
        buyer: none,
        total-value: total-value,
        fees-paid: u0
      }
    )
    
    ;; Add order to user's order list
    (map-set user-orders tx-sender 
      (unwrap! (as-max-len? (append current-user-orders order-id) u50) ERR_INVALID_AMOUNT)
    )
    
    (var-set next-order-id (+ order-id u1))
    
    (print {
      event: "sell-order-created",
      order-id: order-id,
      seller: tx-sender,
      credit-id: credit-id,
      amount: amount,
      price-per-credit: price-per-credit
    })
    
    (ok order-id)
  )
)

(define-public (create-buy-order
    (desired-amount uint)
    (max-price-per-credit uint)
    (project-filter (optional (string-ascii 64)))
    (vintage-filter (optional uint))
  )
  (let 
    (
      (order-id (var-get next-order-id))
      (current-user-orders (get-user-orders tx-sender))
      (total-value (* desired-amount max-price-per-credit))
      (fees (calculate-trading-fee total-value))
      (required-balance (+ total-value fees))
      (user-balance (get-user-trading-balance tx-sender))
    )
    (asserts! (is-marketplace-active) ERR_MARKETPLACE_PAUSED)
    (asserts! (> desired-amount u0) ERR_INVALID_AMOUNT)
    (asserts! (> max-price-per-credit u0) ERR_INVALID_PRICE)
    (asserts! (>= user-balance required-balance) ERR_INSUFFICIENT_FUNDS)
    
    ;; Reserve funds for this order
    (map-set user-balances tx-sender (- user-balance required-balance))
    
    (map-set buy-orders order-id
      {
        buyer: tx-sender,
        desired-amount: desired-amount,
        max-price-per-credit: max-price-per-credit,
        project-filter: project-filter,
        vintage-filter: vintage-filter,
        created-at: block-height,
        filled: false,
        filled-at: none,
        matched-credit-id: none,
        total-value: total-value,
        fees-paid: u0
      }
    )
    
    ;; Add order to user's order list
    (map-set user-orders tx-sender 
      (unwrap! (as-max-len? (append current-user-orders order-id) u50) ERR_INVALID_AMOUNT)
    )
    
    (var-set next-order-id (+ order-id u1))
    
    (print {
      event: "buy-order-created",
      order-id: order-id,
      buyer: tx-sender,
      desired-amount: desired-amount,
      max-price-per-credit: max-price-per-credit
    })
    
    (ok order-id)
  )
)

;; Order Execution Functions
(define-public (fill-sell-order (order-id uint))
  (let 
    (
      (order-data (unwrap! (map-get? market-orders order-id) ERR_ORDER_NOT_FOUND))
      (total-cost (get total-value order-data))
      (fees (calculate-trading-fee total-cost))
      (total-required (+ total-cost fees))
      (buyer-balance (get-user-trading-balance tx-sender))
      (seller-balance (get-user-trading-balance (get seller order-data)))
    )
    (asserts! (is-marketplace-active) ERR_MARKETPLACE_PAUSED)
    (asserts! (not (get filled order-data)) ERR_ORDER_ALREADY_FILLED)
    (asserts! (not (is-eq tx-sender (get seller order-data))) ERR_SELF_TRADE)
    (asserts! (>= buyer-balance total-required) ERR_INSUFFICIENT_FUNDS)
    
    ;; Update order as filled
    (map-set market-orders order-id
      (merge order-data 
        {
          filled: true,
          filled-at: (some block-height),
          buyer: (some tx-sender),
          fees-paid: fees
        }
      )
    )
    
    ;; Transfer funds
    (map-set user-balances tx-sender (- buyer-balance total-required))
    (map-set user-balances (get seller order-data) (+ seller-balance total-cost))
    
    ;; Update marketplace statistics
    (var-set total-volume (+ (var-get total-volume) total-cost))
    (var-set total-trades (+ (var-get total-trades) u1))
    (var-set accumulated-fees (+ (var-get accumulated-fees) fees))
    
    ;; Update price history
    (unwrap-panic (update-price-history (get price-per-credit order-data) (get amount order-data)))
    
    (print {
      event: "order-filled",
      order-id: order-id,
      buyer: tx-sender,
      seller: (get seller order-data),
      amount: (get amount order-data),
      price-per-credit: (get price-per-credit order-data),
      total-value: total-cost,
      fees: fees
    })
    
    (ok true)
  )
)

(define-public (cancel-order (order-id uint))
  (let 
    (
      (sell-order (map-get? market-orders order-id))
      (buy-order (map-get? buy-orders order-id))
    )
    (match sell-order
      order-data
      (begin
        (asserts! (is-eq tx-sender (get seller order-data)) ERR_NOT_AUTHORIZED)
        (asserts! (not (get filled order-data)) ERR_ORDER_ALREADY_FILLED)
        (map-delete market-orders order-id)
        (print { event: "sell-order-cancelled", order-id: order-id })
        (ok true)
      )
      (match buy-order
        buy-data
        (begin
          (asserts! (is-eq tx-sender (get buyer buy-data)) ERR_NOT_AUTHORIZED)
          (asserts! (not (get filled buy-data)) ERR_ORDER_ALREADY_FILLED)
          
          ;; Refund reserved funds
          (let 
            (
              (refund-amount (+ (get total-value buy-data) (calculate-trading-fee (get total-value buy-data))))
              (current-balance (get-user-trading-balance tx-sender))
            )
            (map-set user-balances tx-sender (+ current-balance refund-amount))
          )
          
          (map-delete buy-orders order-id)
          (print { event: "buy-order-cancelled", order-id: order-id })
          (ok true)
        )
        ERR_ORDER_NOT_FOUND
      )
    )
  )
)

;; Market Data Functions
(define-private (update-price-history (price uint) (amount uint))
  (let 
    (
      (current-block block-height)
      (existing-data (map-get? price-history current-block))
    )
    (match existing-data
      data
      (map-set price-history current-block
        {
          average-price: (/ (+ (* (get average-price data) (get volume data)) (* price amount)) (+ (get volume data) amount)),
          volume: (+ (get volume data) amount),
          trades: (+ (get trades data) u1)
        }
      )
      (map-set price-history current-block
        {
          average-price: price,
          volume: amount,
          trades: u1
        }
      )
    )
    (ok true)
  )
)

(define-public (update-project-statistics 
    (project-id (string-ascii 64))
    (price uint)
    (amount uint)
  )
  (let 
    (
      (existing-stats (map-get? trading-statistics project-id))
    )
    (match existing-stats
      stats
      (map-set trading-statistics project-id
        {
          total-volume: (+ (get total-volume stats) (* price amount)),
          total-trades: (+ (get total-trades stats) u1),
          last-price: price,
          high-price: (if (> price (get high-price stats)) price (get high-price stats)),
          low-price: (if (< price (get low-price stats)) price (get low-price stats)),
          last-updated: block-height
        }
      )
      (map-set trading-statistics project-id
        {
          total-volume: (* price amount),
          total-trades: u1,
          last-price: price,
          high-price: price,
          low-price: price,
          last-updated: block-height
        }
      )
    )
    (ok true)
  )
)

;; Administrative Functions
(define-public (pause-marketplace)
  (begin
    (asserts! (is-contract-owner) ERR_NOT_AUTHORIZED)
    (var-set marketplace-paused true)
    (ok true)
  )
)

(define-public (resume-marketplace)
  (begin
    (asserts! (is-contract-owner) ERR_NOT_AUTHORIZED)
    (var-set marketplace-paused false)
    (ok true)
  )
)

(define-public (withdraw-fees (amount uint))
  (let 
    (
      (current-fees (var-get accumulated-fees))
    )
    (asserts! (is-contract-owner) ERR_NOT_AUTHORIZED)
    (asserts! (<= amount current-fees) ERR_INSUFFICIENT_FUNDS)
    (var-set accumulated-fees (- current-fees amount))
    (try! (as-contract (stx-transfer? amount tx-sender CONTRACT_OWNER)))
    (ok amount)
  )
)

;; Initialize marketplace statistics
(begin
  (map-set trading-statistics "global"
    {
      total-volume: u0,
      total-trades: u0,
      last-price: u0,
      high-price: u0,
      low-price: u0,
      last-updated: block-height
    }
  )
)


;; title: marketplace-coordinator
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

