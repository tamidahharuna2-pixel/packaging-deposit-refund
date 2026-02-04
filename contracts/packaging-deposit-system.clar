;; title: packaging-deposit-system
;; version: 1.0.0
;; summary: Reusable packaging deposit refund system
;; description: Smart contract for managing deposits on reusable packaging and processing refunds when returned

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-packaging (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-not-found (err u104))
(define-constant err-invalid-amount (err u105))
(define-constant err-already-refunded (err u106))
(define-constant err-deposit-expired (err u107))
(define-constant err-insufficient-funds (err u108))
(define-constant err-invalid-condition (err u109))
(define-constant err-packaging-not-issued (err u110))
(define-constant err-vendor-not-registered (err u111))
(define-constant err-invalid-status (err u112))

;; Packaging condition ratings
(define-constant condition-excellent u100)
(define-constant condition-good u80)
(define-constant condition-fair u60)
(define-constant condition-poor u40)
(define-constant condition-rejected u0)

;; Packaging status codes
(define-constant status-registered u1)
(define-constant status-issued u2)
(define-constant status-returned u3)
(define-constant status-refunded u4)
(define-constant status-expired u5)
(define-constant status-rejected u6)

;; Default expiration period (blocks)
(define-constant default-expiration-blocks u52560) ;; ~1 year

;; Data Variables
(define-data-var packaging-type-counter uint u0)
(define-data-var deposit-counter uint u0)
(define-data-var total-deposits-held uint u0)
(define-data-var total-refunds-processed uint u0)
(define-data-var total-deposits-collected uint u0)
(define-data-var total-packaging-returned uint u0)
(define-data-var system-active bool true)
(define-data-var minimum-deposit-amount uint u1000000) ;; 1 STX in microSTX

;; Data Maps

;; Packaging type registry
(define-map packaging-types
  { type-id: uint }
  {
    name: (string-ascii 50),
    category: (string-ascii 30),
    material: (string-ascii 30),
    deposit-amount: uint,
    active: bool,
    registered-at: uint,
    total-issued: uint,
    total-returned: uint,
    creator: principal
  }
)

;; Authorized vendors
(define-map authorized-vendors
  { vendor: principal }
  {
    name: (string-ascii 100),
    registered-at: uint,
    active: bool,
    total-issued: uint,
    total-refunded: uint,
    authorized-by: principal
  }
)

;; Individual deposit records
(define-map deposit-records
  { deposit-id: uint }
  {
    packaging-type: uint,
    customer: principal,
    vendor: principal,
    deposit-amount: uint,
    issued-at: uint,
    expires-at: uint,
    status: uint,
    returned-at: (optional uint),
    refunded-at: (optional uint),
    refund-amount: (optional uint),
    condition-rating: (optional uint)
  }
)

;; Customer deposit tracking
(define-map customer-deposits
  { customer: principal, deposit-id: uint }
  { active: bool }
)

;; Vendor statistics
(define-map vendor-statistics
  { vendor: principal }
  {
    total-deposits-held: uint,
    total-refunds-issued: uint,
    active-deposits: uint
  }
)

;; Packaging type statistics
(define-map packaging-statistics
  { type-id: uint }
  {
    total-deposits: uint,
    total-returns: uint,
    total-refunds: uint,
    return-rate: uint
  }
)

;; Public Functions

;; Register a new packaging type
(define-public (register-packaging-type (name (string-ascii 50)) (category (string-ascii 30)) (material (string-ascii 30)) (deposit-amount uint))
  (let
    (
      (type-id (+ (var-get packaging-type-counter) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= deposit-amount (var-get minimum-deposit-amount)) err-invalid-amount)
    (asserts! (var-get system-active) err-not-authorized)
    
    (map-set packaging-types
      { type-id: type-id }
      {
        name: name,
        category: category,
        material: material,
        deposit-amount: deposit-amount,
        active: true,
        registered-at: burn-block-height,
        total-issued: u0,
        total-returned: u0,
        creator: tx-sender
      }
    )
    
    (map-set packaging-statistics
      { type-id: type-id }
      {
        total-deposits: u0,
        total-returns: u0,
        total-refunds: u0,
        return-rate: u0
      }
    )
    
    (var-set packaging-type-counter type-id)
    (ok type-id)
  )
)

;; Register a vendor
(define-public (register-vendor (vendor principal) (vendor-name (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? authorized-vendors { vendor: vendor })) err-already-exists)
    
    (map-set authorized-vendors
      { vendor: vendor }
      {
        name: vendor-name,
        registered-at: burn-block-height,
        active: true,
        total-issued: u0,
        total-refunded: u0,
        authorized-by: tx-sender
      }
    )
    
    (map-set vendor-statistics
      { vendor: vendor }
      {
        total-deposits-held: u0,
        total-refunds-issued: u0,
        active-deposits: u0
      }
    )
    
    (ok true)
  )
)

;; Issue packaging and collect deposit
(define-public (issue-packaging (type-id uint) (customer principal))
  (let
    (
      (packaging-info (unwrap! (map-get? packaging-types { type-id: type-id }) err-invalid-packaging))
      (vendor-info (unwrap! (map-get? authorized-vendors { vendor: tx-sender }) err-not-authorized))
      (deposit-id (+ (var-get deposit-counter) u1))
      (deposit-amt (get deposit-amount packaging-info))
      (expiration-block (+ burn-block-height default-expiration-blocks))
    )
    (asserts! (get active packaging-info) err-invalid-packaging)
    (asserts! (get active vendor-info) err-not-authorized)
    (asserts! (var-get system-active) err-not-authorized)
    
    ;; Transfer deposit from customer to contract
    (try! (stx-transfer? deposit-amt customer (as-contract tx-sender)))
    
    ;; Create deposit record
    (map-set deposit-records
      { deposit-id: deposit-id }
      {
        packaging-type: type-id,
        customer: customer,
        vendor: tx-sender,
        deposit-amount: deposit-amt,
        issued-at: burn-block-height,
        expires-at: expiration-block,
        status: status-issued,
        returned-at: none,
        refunded-at: none,
        refund-amount: none,
        condition-rating: none
      }
    )
    
    ;; Track customer deposit
    (map-set customer-deposits
      { customer: customer, deposit-id: deposit-id }
      { active: true }
    )
    
    ;; Update packaging type stats
    (map-set packaging-types
      { type-id: type-id }
      (merge packaging-info { total-issued: (+ (get total-issued packaging-info) u1) })
    )
    
    ;; Update vendor stats
    (map-set authorized-vendors
      { vendor: tx-sender }
      (merge vendor-info { total-issued: (+ (get total-issued vendor-info) u1) })
    )
    
    ;; Update global statistics
    (var-set deposit-counter deposit-id)
    (var-set total-deposits-held (+ (var-get total-deposits-held) deposit-amt))
    (var-set total-deposits-collected (+ (var-get total-deposits-collected) u1))
    
    ;; Update vendor statistics
    (let
      (
        (vendor-stats (unwrap! (map-get? vendor-statistics { vendor: tx-sender }) err-not-found))
      )
      (map-set vendor-statistics
        { vendor: tx-sender }
        {
          total-deposits-held: (+ (get total-deposits-held vendor-stats) deposit-amt),
          total-refunds-issued: (get total-refunds-issued vendor-stats),
          active-deposits: (+ (get active-deposits vendor-stats) u1)
        }
      )
    )
    
    (ok deposit-id)
  )
)

;; Process packaging return and refund
(define-public (process-return (deposit-id uint) (condition-rating uint))
  (let
    (
      (deposit-info (unwrap! (map-get? deposit-records { deposit-id: deposit-id }) err-not-found))
      (vendor-info (unwrap! (map-get? authorized-vendors { vendor: tx-sender }) err-not-authorized))
      (packaging-info (unwrap! (map-get? packaging-types { type-id: (get packaging-type deposit-info) }) err-invalid-packaging))
      (deposit-amt (get deposit-amount deposit-info))
      (refund-percentage (calculate-refund-percentage condition-rating))
      (refund-amt (/ (* deposit-amt refund-percentage) u100))
    )
    (asserts! (get active vendor-info) err-not-authorized)
    (asserts! (is-eq (get status deposit-info) status-issued) err-invalid-status)
    (asserts! (<= burn-block-height (get expires-at deposit-info)) err-deposit-expired)
    (asserts! (is-valid-condition condition-rating) err-invalid-condition)
    (asserts! (var-get system-active) err-not-authorized)
    
    ;; Update deposit record
    (map-set deposit-records
      { deposit-id: deposit-id }
      (merge deposit-info {
        status: (if (> condition-rating u0) status-refunded status-rejected),
        returned-at: (some burn-block-height),
        refunded-at: (if (> refund-amt u0) (some burn-block-height) none),
        refund-amount: (some refund-amt),
        condition-rating: (some condition-rating)
      })
    )
    
    ;; Process refund if applicable
    (if (> refund-amt u0)
      (begin
        (try! (as-contract (stx-transfer? refund-amt tx-sender (get customer deposit-info))))
        
        ;; Update statistics
        (var-set total-refunds-processed (+ (var-get total-refunds-processed) u1))
        (var-set total-deposits-held (- (var-get total-deposits-held) deposit-amt))
        (var-set total-packaging-returned (+ (var-get total-packaging-returned) u1))
        
        ;; Update packaging type stats
        (map-set packaging-types
          { type-id: (get packaging-type deposit-info) }
          (merge packaging-info { total-returned: (+ (get total-returned packaging-info) u1) })
        )
        
        ;; Update vendor stats
        (map-set authorized-vendors
          { vendor: tx-sender }
          (merge vendor-info { total-refunded: (+ (get total-refunded vendor-info) u1) })
        )
        
        ;; Update vendor statistics
        (let
          (
            (vendor-stats (unwrap! (map-get? vendor-statistics { vendor: tx-sender }) err-not-found))
          )
          (map-set vendor-statistics
            { vendor: tx-sender }
            {
              total-deposits-held: (- (get total-deposits-held vendor-stats) deposit-amt),
              total-refunds-issued: (+ (get total-refunds-issued vendor-stats) refund-amt),
              active-deposits: (if (> (get active-deposits vendor-stats) u0) (- (get active-deposits vendor-stats) u1) u0)
            }
          )
        )
        
        ;; Update packaging statistics
        (let
          (
            (pack-stats (unwrap! (map-get? packaging-statistics { type-id: (get packaging-type deposit-info) }) err-not-found))
            (new-returns (+ (get total-returns pack-stats) u1))
            (new-refunds (+ (get total-refunds pack-stats) u1))
            (total-deps (get total-deposits pack-stats))
          )
          (map-set packaging-statistics
            { type-id: (get packaging-type deposit-info) }
            {
              total-deposits: total-deps,
              total-returns: new-returns,
              total-refunds: new-refunds,
              return-rate: (if (> total-deps u0) (/ (* new-returns u100) total-deps) u0)
            }
          )
        )
      )
      true
    )
    
    ;; Deactivate customer deposit
    (map-set customer-deposits
      { customer: (get customer deposit-info), deposit-id: deposit-id }
      { active: false }
    )
    
    (ok refund-amt)
  )
)

;; Update packaging type status
(define-public (update-packaging-type-status (type-id uint) (active bool))
  (let
    (
      (packaging-info (unwrap! (map-get? packaging-types { type-id: type-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set packaging-types
      { type-id: type-id }
      (merge packaging-info { active: active })
    )
    
    (ok true)
  )
)

;; Update vendor status
(define-public (update-vendor-status (vendor principal) (active bool))
  (let
    (
      (vendor-info (unwrap! (map-get? authorized-vendors { vendor: vendor }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set authorized-vendors
      { vendor: vendor }
      (merge vendor-info { active: active })
    )
    
    (ok true)
  )
)

;; Claim expired deposit
(define-public (claim-expired-deposit (deposit-id uint))
  (let
    (
      (deposit-info (unwrap! (map-get? deposit-records { deposit-id: deposit-id }) err-not-found))
      (deposit-amt (get deposit-amount deposit-info))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status deposit-info) status-issued) err-invalid-status)
    (asserts! (> burn-block-height (get expires-at deposit-info)) err-invalid-status)
    
    ;; Update status to expired
    (map-set deposit-records
      { deposit-id: deposit-id }
      (merge deposit-info { status: status-expired })
    )
    
    ;; Update statistics
    (var-set total-deposits-held (- (var-get total-deposits-held) deposit-amt))
    
    ;; Deactivate customer deposit
    (map-set customer-deposits
      { customer: (get customer deposit-info), deposit-id: deposit-id }
      { active: false }
    )
    
    (ok deposit-amt)
  )
)

;; Toggle system active status
(define-public (toggle-system-status (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set system-active active)
    (ok true)
  )
)

;; Update minimum deposit amount
(define-public (update-minimum-deposit (new-amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-amount u0) err-invalid-amount)
    (var-set minimum-deposit-amount new-amount)
    (ok true)
  )
)

;; Read-Only Functions

;; Get packaging type details
(define-read-only (get-packaging-type (type-id uint))
  (ok (map-get? packaging-types { type-id: type-id }))
)

;; Get vendor information
(define-read-only (get-vendor-info (vendor principal))
  (ok (map-get? authorized-vendors { vendor: vendor }))
)

;; Get deposit record
(define-read-only (get-deposit-record (deposit-id uint))
  (ok (map-get? deposit-records { deposit-id: deposit-id }))
)

;; Get vendor statistics
(define-read-only (get-vendor-statistics (vendor principal))
  (ok (map-get? vendor-statistics { vendor: vendor }))
)

;; Get packaging statistics
(define-read-only (get-packaging-statistics (type-id uint))
  (ok (map-get? packaging-statistics { type-id: type-id }))
)

;; Check if customer has active deposit
(define-read-only (has-active-deposit (customer principal) (deposit-id uint))
  (match (map-get? customer-deposits { customer: customer, deposit-id: deposit-id })
    deposit-data (ok (get active deposit-data))
    (ok false)
  )
)

;; Get system statistics
(define-read-only (get-system-statistics)
  (ok {
    total-deposits-held: (var-get total-deposits-held),
    total-refunds-processed: (var-get total-refunds-processed),
    total-deposits-collected: (var-get total-deposits-collected),
    total-packaging-returned: (var-get total-packaging-returned),
    packaging-types-count: (var-get packaging-type-counter),
    total-deposits-count: (var-get deposit-counter),
    system-active: (var-get system-active)
  })
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; Check if vendor is authorized
(define-read-only (is-vendor-authorized (vendor principal))
  (match (map-get? authorized-vendors { vendor: vendor })
    vendor-data (ok (get active vendor-data))
    (ok false)
  )
)

;; Get deposit expiration block
(define-read-only (get-deposit-expiration (deposit-id uint))
  (match (map-get? deposit-records { deposit-id: deposit-id })
    deposit-data (ok (some (get expires-at deposit-data)))
    (ok none)
  )
)

;; Calculate refund percentage based on condition
(define-read-only (get-refund-percentage (condition uint))
  (ok (calculate-refund-percentage condition))
)

;; Get minimum deposit amount
(define-read-only (get-minimum-deposit-amount)
  (ok (var-get minimum-deposit-amount))
)

;; Check if system is active
(define-read-only (is-system-active)
  (ok (var-get system-active))
)

;; Private Functions

;; Calculate refund percentage based on condition rating
(define-private (calculate-refund-percentage (condition uint))
  (if (is-eq condition condition-excellent)
    u100
    (if (is-eq condition condition-good)
      u80
      (if (is-eq condition condition-fair)
        u60
        (if (is-eq condition condition-poor)
          u40
          u0
        )
      )
    )
  )
)

;; Validate condition rating
(define-private (is-valid-condition (condition uint))
  (or
    (is-eq condition condition-excellent)
    (or
      (is-eq condition condition-good)
      (or
        (is-eq condition condition-fair)
        (or
          (is-eq condition condition-poor)
          (is-eq condition condition-rejected)
        )
      )
    )
  )
)

