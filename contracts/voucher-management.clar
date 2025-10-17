;; EduVouch Voucher Management Contract
;; Handles creation, issuance, and redemption of educational vouchers
;; Provides secure anti-fraud mechanisms and transparent tracking

;; ===================
;; CONSTANTS & ERRORS
;; ===================

(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-VOUCHER-NOT-FOUND (err u101))
(define-constant ERR-INSUFFICIENT-BALANCE (err u102))
(define-constant ERR-VOUCHER-EXPIRED (err u103))
(define-constant ERR-VOUCHER-INACTIVE (err u104))
(define-constant ERR-INVALID-AMOUNT (err u105))
(define-constant ERR-INVALID-EXPIRY (err u106))
(define-constant ERR-ALREADY-REDEEMED (err u107))
(define-constant ERR-INVALID-PROVIDER (err u108))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-VOUCHER-VALUE u1000000) ;; 1 STX minimum
(define-constant MAX-VOUCHER-VALUE u1000000000000) ;; 1M STX maximum
(define-constant MIN-EXPIRY-BLOCKS u1440) ;; ~10 days minimum
(define-constant MAX-EXPIRY-BLOCKS u52560) ;; ~1 year maximum

;; Voucher types
(define-constant VOUCHER-TYPE-GENERAL "GENERAL")
(define-constant VOUCHER-TYPE-VOCATIONAL "VOCATIONAL")
(define-constant VOUCHER-TYPE-HIGHER-ED "HIGHER_ED")
(define-constant VOUCHER-TYPE-PROFESSIONAL "PROFESSIONAL")
(define-constant VOUCHER-TYPE-SPECIAL-NEEDS "SPECIAL_NEEDS")

;; Voucher statuses
(define-constant STATUS-ACTIVE "ACTIVE")
(define-constant STATUS-PARTIALLY-USED "PARTIAL")
(define-constant STATUS-FULLY-REDEEMED "REDEEMED")
(define-constant STATUS-EXPIRED "EXPIRED")
(define-constant STATUS-CANCELLED "CANCELLED")

;; ===================
;; DATA STORAGE
;; ===================

;; Voucher counter for unique IDs
(define-data-var voucher-counter uint u0)

;; Authorized voucher issuers
(define-map authorized-issuers principal bool)

;; Main voucher storage
(define-map vouchers
    uint
    {
        recipient: principal,
        issuer: principal,
        original-value: uint,
        remaining-balance: uint,
        voucher-type: (string-ascii 20),
        issued-at: uint,
        expires-at: uint,
        status: (string-ascii 15),
        description: (string-ascii 200),
        usage-count: uint
    }
)

;; Voucher redemption history
(define-map redemption-history
    {voucher-id: uint, redemption-id: uint}
    {
        provider: principal,
        amount: uint,
        course-reference: (string-ascii 100),
        redeemed-at: uint,
        transaction-hash: (string-ascii 64)
    }
)

;; Track redemption counters per voucher
(define-map voucher-redemption-counters uint uint)

;; User voucher ownership tracking
(define-map user-vouchers
    {user: principal, voucher-id: uint}
    bool
)

;; Issuer statistics
(define-map issuer-stats
    principal
    {
        total-issued: uint,
        total-value-issued: uint,
        total-redeemed: uint,
        total-value-redeemed: uint
    }
)

;; User statistics
(define-map user-stats
    principal
    {
        vouchers-received: uint,
        total-value-received: uint,
        vouchers-redeemed: uint,
        total-value-redeemed: uint
    }
)

;; System statistics
(define-data-var total-vouchers-issued uint u0)
(define-data-var total-value-in-circulation uint u0)
(define-data-var total-redemptions uint u0)
(define-data-var total-value-redeemed uint u0)

;; ===================
;; ADMIN FUNCTIONS
;; ===================

;; Add authorized issuer
(define-public (add-authorized-issuer (issuer principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-set authorized-issuers issuer true)
        (ok true)
    )
)

;; Remove authorized issuer
(define-public (remove-authorized-issuer (issuer principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-delete authorized-issuers issuer)
        (ok true)
    )
)

;; ===================
;; VOUCHER FUNCTIONS
;; ===================

;; Issue new voucher
(define-public (issue-voucher
    (recipient principal)
    (value uint)
    (voucher-type (string-ascii 20))
    (expiry-blocks uint)
    (description (string-ascii 200))
  )
  (let (
    (issuer tx-sender)
    (current-block stacks-block-height)
    (voucher-id (+ (var-get voucher-counter) u1))
    (expires-at (+ current-block expiry-blocks))
  )
    ;; Validate issuer authorization
    (asserts! (default-to false (map-get? authorized-issuers issuer)) ERR-NOT-AUTHORIZED)
    
    ;; Validate inputs
    (asserts! (>= value MIN-VOUCHER-VALUE) ERR-INVALID-AMOUNT)
    (asserts! (<= value MAX-VOUCHER-VALUE) ERR-INVALID-AMOUNT)
    (asserts! (>= expiry-blocks MIN-EXPIRY-BLOCKS) ERR-INVALID-EXPIRY)
    (asserts! (<= expiry-blocks MAX-EXPIRY-BLOCKS) ERR-INVALID-EXPIRY)
    (asserts! (is-valid-voucher-type voucher-type) ERR-INVALID-AMOUNT)
    
    ;; Create the voucher
    (map-set vouchers voucher-id {
        recipient: recipient,
        issuer: issuer,
        original-value: value,
        remaining-balance: value,
        voucher-type: voucher-type,
        issued-at: current-block,
        expires-at: expires-at,
        status: STATUS-ACTIVE,
        description: description,
        usage-count: u0
    })
    
    ;; Set user ownership
    (map-set user-vouchers {user: recipient, voucher-id: voucher-id} true)
    
    ;; Initialize redemption counter
    (map-set voucher-redemption-counters voucher-id u0)
    
    ;; Update counters and statistics
    (var-set voucher-counter voucher-id)
    (var-set total-vouchers-issued (+ (var-get total-vouchers-issued) u1))
    (var-set total-value-in-circulation (+ (var-get total-value-in-circulation) value))
    
    ;; Update issuer stats
    (update-issuer-stats issuer value u0)
    
    ;; Update user stats
    (update-user-receive-stats recipient value)
    
    (ok voucher-id)
  )
)

;; Redeem voucher for course payment
(define-public (redeem-voucher
    (voucher-id uint)
    (provider principal)
    (amount uint)
    (course-reference (string-ascii 100))
  )
  (let (
    (voucher (unwrap! (map-get? vouchers voucher-id) ERR-VOUCHER-NOT-FOUND))
    (current-block stacks-block-height)
    (current-counter (default-to u0 (map-get? voucher-redemption-counters voucher-id)))
    (new-redemption-id (+ current-counter u1))
    (new-balance (- (get remaining-balance voucher) amount))
  )
    ;; Validate voucher ownership or authorization
    (asserts! (or 
        (is-eq tx-sender (get recipient voucher))
        (default-to false (map-get? authorized-issuers tx-sender))
      ) ERR-NOT-AUTHORIZED)
    
    ;; Validate voucher status
    (asserts! (not (is-eq (get status voucher) STATUS-EXPIRED)) ERR-VOUCHER-EXPIRED)
    (asserts! (not (is-eq (get status voucher) STATUS-CANCELLED)) ERR-VOUCHER-INACTIVE)
    (asserts! (not (is-eq (get status voucher) STATUS-FULLY-REDEEMED)) ERR-ALREADY-REDEEMED)
    
    ;; Validate expiry
    (asserts! (< current-block (get expires-at voucher)) ERR-VOUCHER-EXPIRED)
    
    ;; Validate amount
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= amount (get remaining-balance voucher)) ERR-INSUFFICIENT-BALANCE)
    
    ;; Record redemption
    (map-set redemption-history {voucher-id: voucher-id, redemption-id: new-redemption-id} {
        provider: provider,
        amount: amount,
        course-reference: course-reference,
        redeemed-at: current-block,
        transaction-hash: "pending" ;; Would be filled by external process
    })
    
    ;; Update voucher
    (map-set vouchers voucher-id (merge voucher {
        remaining-balance: new-balance,
        status: (if (is-eq new-balance u0) STATUS-FULLY-REDEEMED STATUS-PARTIALLY-USED),
        usage-count: (+ (get usage-count voucher) u1)
    }))
    
    ;; Update redemption counter
    (map-set voucher-redemption-counters voucher-id new-redemption-id)
    
    ;; Update global statistics
    (var-set total-redemptions (+ (var-get total-redemptions) u1))
    (var-set total-value-redeemed (+ (var-get total-value-redeemed) amount))
    (var-set total-value-in-circulation (- (var-get total-value-in-circulation) amount))
    
    ;; Update issuer and user statistics
    (update-issuer-stats (get issuer voucher) u0 amount)
    (update-user-redeem-stats (get recipient voucher) amount)
    
    (ok new-redemption-id)
  )
)

;; Transfer voucher to another user
(define-public (transfer-voucher (voucher-id uint) (new-recipient principal))
  (let (
    (voucher (unwrap! (map-get? vouchers voucher-id) ERR-VOUCHER-NOT-FOUND))
    (current-block stacks-block-height)
  )
    ;; Validate ownership
    (asserts! (is-eq tx-sender (get recipient voucher)) ERR-NOT-AUTHORIZED)
    
    ;; Validate voucher is active and not expired
    (asserts! (not (is-eq (get status voucher) STATUS-EXPIRED)) ERR-VOUCHER-EXPIRED)
    (asserts! (not (is-eq (get status voucher) STATUS-CANCELLED)) ERR-VOUCHER-INACTIVE)
    (asserts! (< current-block (get expires-at voucher)) ERR-VOUCHER-EXPIRED)
    (asserts! (> (get remaining-balance voucher) u0) ERR-INSUFFICIENT-BALANCE)
    
    ;; Update voucher recipient
    (map-set vouchers voucher-id (merge voucher {recipient: new-recipient}))
    
    ;; Update ownership tracking
    (map-delete user-vouchers {user: tx-sender, voucher-id: voucher-id})
    (map-set user-vouchers {user: new-recipient, voucher-id: voucher-id} true)
    
    (ok true)
  )
)

;; Cancel voucher (issuer only)
(define-public (cancel-voucher (voucher-id uint) (reason (string-ascii 200)))
  (let (
    (voucher (unwrap! (map-get? vouchers voucher-id) ERR-VOUCHER-NOT-FOUND))
    (remaining-value (get remaining-balance voucher))
  )
    ;; Only issuer can cancel
    (asserts! (is-eq tx-sender (get issuer voucher)) ERR-NOT-AUTHORIZED)
    
    ;; Can't cancel already fully redeemed vouchers
    (asserts! (not (is-eq (get status voucher) STATUS-FULLY-REDEEMED)) ERR-ALREADY-REDEEMED)
    
    ;; Update voucher status
    (map-set vouchers voucher-id (merge voucher {
        status: STATUS-CANCELLED,
        remaining-balance: u0
    }))
    
    ;; Update circulation
    (var-set total-value-in-circulation (- (var-get total-value-in-circulation) remaining-value))
    
    (ok true)
  )
)

;; ===================
;; READ-ONLY FUNCTIONS
;; ===================

;; Get voucher details
(define-read-only (get-voucher (voucher-id uint))
  (map-get? vouchers voucher-id)
)

;; Get voucher redemption history
(define-read-only (get-redemption (voucher-id uint) (redemption-id uint))
  (map-get? redemption-history {voucher-id: voucher-id, redemption-id: redemption-id})
)

;; Check if user owns voucher
(define-read-only (owns-voucher (user principal) (voucher-id uint))
  (default-to false (map-get? user-vouchers {user: user, voucher-id: voucher-id}))
)

;; Get issuer authorization status
(define-read-only (is-authorized-issuer (issuer principal))
  (default-to false (map-get? authorized-issuers issuer))
)

;; Get issuer statistics
(define-read-only (get-issuer-stats (issuer principal))
  (map-get? issuer-stats issuer)
)

;; Get user statistics
(define-read-only (get-user-stats (user principal))
  (map-get? user-stats user)
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-vouchers-issued: (var-get total-vouchers-issued),
    total-value-in-circulation: (var-get total-value-in-circulation),
    total-redemptions: (var-get total-redemptions),
    total-value-redeemed: (var-get total-value-redeemed),
    current-voucher-counter: (var-get voucher-counter)
  }
)

;; Check if voucher is valid and active
(define-read-only (is-voucher-valid (voucher-id uint))
  (let (
    (voucher (map-get? vouchers voucher-id))
    (current-block stacks-block-height)
  )
    (match voucher
      some-voucher
        (and
          (< current-block (get expires-at some-voucher))
          (> (get remaining-balance some-voucher) u0)
          (not (is-eq (get status some-voucher) STATUS-CANCELLED))
          (not (is-eq (get status some-voucher) STATUS-EXPIRED))
        )
      false
    )
  )
)

;; ===================
;; PRIVATE FUNCTIONS
;; ===================

;; Validate voucher type
(define-private (is-valid-voucher-type (voucher-type (string-ascii 20)))
  (or
    (is-eq voucher-type VOUCHER-TYPE-GENERAL)
    (is-eq voucher-type VOUCHER-TYPE-VOCATIONAL)
    (is-eq voucher-type VOUCHER-TYPE-HIGHER-ED)
    (is-eq voucher-type VOUCHER-TYPE-PROFESSIONAL)
    (is-eq voucher-type VOUCHER-TYPE-SPECIAL-NEEDS)
  )
)

;; Update issuer statistics
(define-private (update-issuer-stats (issuer principal) (issued-value uint) (redeemed-value uint))
  (let (
    (current-stats (default-to 
        {total-issued: u0, total-value-issued: u0, total-redeemed: u0, total-value-redeemed: u0}
        (map-get? issuer-stats issuer)
    ))
  )
    (map-set issuer-stats issuer {
        total-issued: (+ (get total-issued current-stats) (if (> issued-value u0) u1 u0)),
        total-value-issued: (+ (get total-value-issued current-stats) issued-value),
        total-redeemed: (+ (get total-redeemed current-stats) (if (> redeemed-value u0) u1 u0)),
        total-value-redeemed: (+ (get total-value-redeemed current-stats) redeemed-value)
    })
  )
)

;; Update user receive statistics
(define-private (update-user-receive-stats (user principal) (value uint))
  (let (
    (current-stats (default-to 
        {vouchers-received: u0, total-value-received: u0, vouchers-redeemed: u0, total-value-redeemed: u0}
        (map-get? user-stats user)
    ))
  )
    (map-set user-stats user {
        vouchers-received: (+ (get vouchers-received current-stats) u1),
        total-value-received: (+ (get total-value-received current-stats) value),
        vouchers-redeemed: (get vouchers-redeemed current-stats),
        total-value-redeemed: (get total-value-redeemed current-stats)
    })
  )
)

;; Update user redeem statistics
(define-private (update-user-redeem-stats (user principal) (value uint))
  (let (
    (current-stats (default-to 
        {vouchers-received: u0, total-value-received: u0, vouchers-redeemed: u0, total-value-redeemed: u0}
        (map-get? user-stats user)
    ))
  )
    (map-set user-stats user {
        vouchers-received: (get vouchers-received current-stats),
        total-value-received: (get total-value-received current-stats),
        vouchers-redeemed: (+ (get vouchers-redeemed current-stats) u1),
        total-value-redeemed: (+ (get total-value-redeemed current-stats) value)
    })
  )
)
