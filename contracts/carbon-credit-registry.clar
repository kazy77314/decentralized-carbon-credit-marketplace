;; Carbon Credit Registry Contract
;; Manages carbon credit issuance, ownership tracking, and retirement

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_CREDIT_NOT_FOUND (err u101))
(define-constant ERR_INSUFFICIENT_CREDITS (err u102))
(define-constant ERR_ALREADY_RETIRED (err u103))
(define-constant ERR_INVALID_AMOUNT (err u104))
(define-constant ERR_INVALID_PROJECT (err u105))
(define-constant ERR_TRANSFER_FAILED (err u106))
(define-constant ERR_SELF_TRANSFER (err u107))
(define-constant ERR_CREDIT_ALREADY_EXISTS (err u108))
(define-constant ERR_INVALID_VERIFICATION (err u109))

;; Contract deployer
(define-constant CONTRACT_OWNER tx-sender)

;; Data Variables
(define-data-var next-credit-id uint u1)
(define-data-var total-credits-issued uint u0)
(define-data-var total-credits-retired uint u0)

;; Data Structures
(define-map carbon-credits
  uint
  {
    project-id: (string-ascii 64),
    issuer: principal,
    owner: principal,
    amount: uint,
    vintage: uint,
    verification-standard: (string-ascii 32),
    issuance-date: uint,
    retirement-date: (optional uint),
    retired: bool,
    metadata-uri: (optional (string-ascii 256))
  }
)

(define-map project-registry
  (string-ascii 64)
  {
    developer: principal,
    name: (string-ascii 128),
    location: (string-ascii 64),
    methodology: (string-ascii 64),
    verification-body: (string-ascii 64),
    total-credits: uint,
    active: bool
  }
)

(define-map user-balances
  principal
  uint
)

(define-map project-credits
  (string-ascii 64)
  (list 100 uint)
)

(define-map verified-issuers
  principal
  bool
)

(define-map retirement-records
  uint
  {
    retiree: principal,
    purpose: (string-ascii 128),
    retirement-date: uint
  }
)

;; Authorization Functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT_OWNER)
)

(define-private (is-verified-issuer (issuer principal))
  (default-to false (map-get? verified-issuers issuer))
)

(define-private (is-credit-owner (credit-id uint) (user principal))
  (match (map-get? carbon-credits credit-id)
    credit-data (is-eq (get owner credit-data) user)
    false
  )
)

;; Read Functions
(define-read-only (get-carbon-credit (credit-id uint))
  (map-get? carbon-credits credit-id)
)

(define-read-only (get-project (project-id (string-ascii 64)))
  (map-get? project-registry project-id)
)

(define-read-only (get-user-balance (user principal))
  (default-to u0 (map-get? user-balances user))
)

(define-read-only (get-total-credits-issued)
  (var-get total-credits-issued)
)

(define-read-only (get-total-credits-retired)
  (var-get total-credits-retired)
)

(define-read-only (get-project-credits (project-id (string-ascii 64)))
  (default-to (list) (map-get? project-credits project-id))
)

(define-read-only (is-credit-retired (credit-id uint))
  (match (map-get? carbon-credits credit-id)
    credit-data (get retired credit-data)
    false
  )
)

(define-read-only (get-retirement-record (credit-id uint))
  (map-get? retirement-records credit-id)
)

;; Project Management Functions
(define-public (register-project 
    (project-id (string-ascii 64))
    (name (string-ascii 128))
    (location (string-ascii 64))
    (methodology (string-ascii 64))
    (verification-body (string-ascii 64))
  )
  (begin
    (asserts! (is-verified-issuer tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (is-none (map-get? project-registry project-id)) ERR_CREDIT_ALREADY_EXISTS)
    (map-set project-registry project-id
      {
        developer: tx-sender,
        name: name,
        location: location,
        methodology: methodology,
        verification-body: verification-body,
        total-credits: u0,
        active: true
      }
    )
    (ok project-id)
  )
)

(define-public (deactivate-project (project-id (string-ascii 64)))
  (let 
    (
      (project-data (unwrap! (map-get? project-registry project-id) ERR_INVALID_PROJECT))
    )
    (asserts! (or (is-contract-owner) (is-eq tx-sender (get developer project-data))) ERR_NOT_AUTHORIZED)
    (map-set project-registry project-id
      (merge project-data { active: false })
    )
    (ok true)
  )
)

;; Issuer Management Functions
(define-public (add-verified-issuer (issuer principal))
  (begin
    (asserts! (is-contract-owner) ERR_NOT_AUTHORIZED)
    (map-set verified-issuers issuer true)
    (ok issuer)
  )
)

(define-public (remove-verified-issuer (issuer principal))
  (begin
    (asserts! (is-contract-owner) ERR_NOT_AUTHORIZED)
    (map-delete verified-issuers issuer)
    (ok issuer)
  )
)

;; Credit Issuance Functions
(define-public (issue-carbon-credits
    (project-id (string-ascii 64))
    (recipient principal)
    (amount uint)
    (vintage uint)
    (verification-standard (string-ascii 32))
    (metadata-uri (optional (string-ascii 256)))
  )
  (let 
    (
      (credit-id (var-get next-credit-id))
      (project-data (unwrap! (map-get? project-registry project-id) ERR_INVALID_PROJECT))
      (current-balance (get-user-balance recipient))
      (current-project-credits (get-project-credits project-id))
    )
    (asserts! (is-verified-issuer tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (get active project-data) ERR_INVALID_PROJECT)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    
    ;; Create credit record
    (map-set carbon-credits credit-id
      {
        project-id: project-id,
        issuer: tx-sender,
        owner: recipient,
        amount: amount,
        vintage: vintage,
        verification-standard: verification-standard,
        issuance-date: block-height,
        retirement-date: none,
        retired: false,
        metadata-uri: metadata-uri
      }
    )
    
    ;; Update balances and counters
    (map-set user-balances recipient (+ current-balance amount))
    (var-set next-credit-id (+ credit-id u1))
    (var-set total-credits-issued (+ (var-get total-credits-issued) amount))
    
    ;; Update project records
    (map-set project-registry project-id
      (merge project-data { total-credits: (+ (get total-credits project-data) amount) })
    )
    
    ;; Add credit to project credits list
    (map-set project-credits project-id 
      (unwrap! (as-max-len? (append current-project-credits credit-id) u100) ERR_INVALID_AMOUNT)
    )
    
    (print {
      event: "credit-issued",
      credit-id: credit-id,
      project-id: project-id,
      recipient: recipient,
      amount: amount,
      issuer: tx-sender
    })
    
    (ok credit-id)
  )
)

;; Transfer Functions
(define-public (transfer-credits (credit-id uint) (recipient principal))
  (let 
    (
      (credit-data (unwrap! (map-get? carbon-credits credit-id) ERR_CREDIT_NOT_FOUND))
      (sender-balance (get-user-balance tx-sender))
      (recipient-balance (get-user-balance recipient))
      (credit-amount (get amount credit-data))
    )
    (asserts! (is-credit-owner credit-id tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (not (get retired credit-data)) ERR_ALREADY_RETIRED)
    (asserts! (not (is-eq tx-sender recipient)) ERR_SELF_TRANSFER)
    (asserts! (>= sender-balance credit-amount) ERR_INSUFFICIENT_CREDITS)
    
    ;; Update credit ownership
    (map-set carbon-credits credit-id
      (merge credit-data { owner: recipient })
    )
    
    ;; Update balances
    (map-set user-balances tx-sender (- sender-balance credit-amount))
    (map-set user-balances recipient (+ recipient-balance credit-amount))
    
    (print {
      event: "credit-transferred",
      credit-id: credit-id,
      from: tx-sender,
      to: recipient,
      amount: credit-amount
    })
    
    (ok true)
  )
)

;; Retirement Functions
(define-public (retire-credits 
    (credit-id uint) 
    (purpose (string-ascii 128))
  )
  (let 
    (
      (credit-data (unwrap! (map-get? carbon-credits credit-id) ERR_CREDIT_NOT_FOUND))
      (owner-balance (get-user-balance tx-sender))
      (credit-amount (get amount credit-data))
    )
    (asserts! (is-credit-owner credit-id tx-sender) ERR_NOT_AUTHORIZED)
    (asserts! (not (get retired credit-data)) ERR_ALREADY_RETIRED)
    (asserts! (>= owner-balance credit-amount) ERR_INSUFFICIENT_CREDITS)
    
    ;; Mark credit as retired
    (map-set carbon-credits credit-id
      (merge credit-data 
        { 
          retired: true,
          retirement-date: (some block-height)
        }
      )
    )
    
    ;; Record retirement details
    (map-set retirement-records credit-id
      {
        retiree: tx-sender,
        purpose: purpose,
        retirement-date: block-height
      }
    )
    
    ;; Update balances and counters
    (map-set user-balances tx-sender (- owner-balance credit-amount))
    (var-set total-credits-retired (+ (var-get total-credits-retired) credit-amount))
    
    (print {
      event: "credit-retired",
      credit-id: credit-id,
      retiree: tx-sender,
      amount: credit-amount,
      purpose: purpose
    })
    
    (ok true)
  )
)

;; Administrative Functions
(define-public (update-credit-metadata 
    (credit-id uint) 
    (new-metadata-uri (string-ascii 256))
  )
  (let 
    (
      (credit-data (unwrap! (map-get? carbon-credits credit-id) ERR_CREDIT_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get issuer credit-data)) ERR_NOT_AUTHORIZED)
    (map-set carbon-credits credit-id
      (merge credit-data { metadata-uri: (some new-metadata-uri) })
    )
    (ok true)
  )
)

;; Initialize contract
(begin
  (map-set verified-issuers CONTRACT_OWNER true)
)


;; title: carbon-credit-registry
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

