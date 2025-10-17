;; EduVouch Education Providers Contract
;; Manages registration, verification, and course offerings of education providers
;; Handles provider credentials, course catalog, and redemption authorization

;; ===================
;; CONSTANTS & ERRORS
;; ===================

(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-PROVIDER-NOT-FOUND (err u201))
(define-constant ERR-PROVIDER-EXISTS (err u202))
(define-constant ERR-COURSE-NOT-FOUND (err u203))
(define-constant ERR-COURSE-EXISTS (err u204))
(define-constant ERR-INVALID-INPUT (err u205))
(define-constant ERR-NOT-VERIFIED (err u206))
(define-constant ERR-INSUFFICIENT-RATING (err u207))
(define-constant ERR-COURSE-INACTIVE (err u208))
(define-constant ERR-INVALID-PRICE (err u209))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant MIN-COURSE-PRICE u100000) ;; 0.1 STX minimum
(define-constant MAX-COURSE-PRICE u100000000000) ;; 100K STX maximum
(define-constant MIN-RATING u1)
(define-constant MAX-RATING u5)
(define-constant VERIFICATION-PERIOD u26280) ;; ~6 months in blocks

;; Provider verification statuses
(define-constant VERIFICATION-PENDING "PENDING")
(define-constant VERIFICATION-VERIFIED "VERIFIED")
(define-constant VERIFICATION-REJECTED "REJECTED")
(define-constant VERIFICATION-SUSPENDED "SUSPENDED")
(define-constant VERIFICATION-EXPIRED "EXPIRED")

;; Course categories
(define-constant CATEGORY-GENERAL "GENERAL")
(define-constant CATEGORY-VOCATIONAL "VOCATIONAL")
(define-constant CATEGORY-HIGHER-ED "HIGHER_ED")
(define-constant CATEGORY-PROFESSIONAL "PROFESSIONAL")
(define-constant CATEGORY-SPECIAL-NEEDS "SPECIAL_NEEDS")
(define-constant CATEGORY-CERTIFICATION "CERTIFICATION")

;; Course statuses
(define-constant COURSE-STATUS-ACTIVE "ACTIVE")
(define-constant COURSE-STATUS-INACTIVE "INACTIVE")
(define-constant COURSE-STATUS-FULL "FULL")
(define-constant COURSE-STATUS-COMPLETED "COMPLETED")

;; ===================
;; DATA STORAGE
;; ===================

;; Course counter for unique IDs
(define-data-var course-counter uint u0)

;; Authorized verifiers (e.g., education departments, accreditation bodies)
(define-map authorized-verifiers principal bool)

;; Education provider registration
(define-map education-providers
    principal
    {
        name: (string-ascii 100),
        license-number: (string-ascii 50),
        contact-email: (string-ascii 100),
        website: (string-ascii 100),
        address: (string-ascii 200),
        specialization: (string-ascii 100),
        registration-date: uint,
        verification-status: (string-ascii 15),
        verification-date: (optional uint),
        verified-by: (optional principal),
        rating: uint,
        total-students: uint,
        total-courses-offered: uint,
        total-voucher-redemptions: uint,
        total-voucher-value-redeemed: uint,
        is-active: bool
    }
)

;; Provider verification details
(define-map provider-verifications
    principal
    {
        verifier: principal,
        verification-date: uint,
        verification-notes: (string-ascii 300),
        next-review-date: uint,
        documents-verified: bool,
        accreditation-checked: bool
    }
)

;; Course offerings
(define-map courses
    uint
    {
        provider: principal,
        title: (string-ascii 100),
        description: (string-ascii 500),
        category: (string-ascii 20),
        price: uint,
        duration-hours: uint,
        max-students: uint,
        current-enrollment: uint,
        max-voucher-coverage: uint,
        eligibility-requirements: (string-ascii 200),
        start-date: uint,
        end-date: uint,
        status: (string-ascii 15),
        created-at: uint,
        updated-at: uint
    }
)

;; Provider course listings (for easy lookup)
(define-map provider-courses
    {provider: principal, course-id: uint}
    bool
)

;; Course enrollments
(define-map course-enrollments
    {course-id: uint, student: principal}
    {
        enrolled-at: uint,
        payment-method: (string-ascii 20),
        voucher-id: (optional uint),
        amount-paid: uint,
        completion-status: (string-ascii 15),
        completion-date: (optional uint)
    }
)

;; Provider ratings and reviews
(define-map provider-reviews
    {provider: principal, reviewer: principal, review-date: uint}
    {
        rating: uint,
        review-text: (string-ascii 300),
        course-id: (optional uint),
        verified-enrollment: bool
    }
)

;; System statistics
(define-data-var total-providers uint u0)
(define-data-var total-verified-providers uint u0)
(define-data-var total-courses uint u0)
(define-data-var total-active-courses uint u0)

;; ===================
;; ADMIN FUNCTIONS
;; ===================

;; Add authorized verifier
(define-public (add-authorized-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-set authorized-verifiers verifier true)
        (ok true)
    )
)

;; Remove authorized verifier
(define-public (remove-authorized-verifier (verifier principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (map-delete authorized-verifiers verifier)
        (ok true)
    )
)

;; ===================
;; PROVIDER FUNCTIONS
;; ===================

;; Register as education provider
(define-public (register-provider
    (name (string-ascii 100))
    (license-number (string-ascii 50))
    (contact-email (string-ascii 100))
    (website (string-ascii 100))
    (address (string-ascii 200))
    (specialization (string-ascii 100))
  )
  (let (
    (provider tx-sender)
    (current-block stacks-block-height)
  )
    ;; Check if provider already exists
    (asserts! (is-none (map-get? education-providers provider)) ERR-PROVIDER-EXISTS)
    
    ;; Validate inputs
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len license-number) u0) ERR-INVALID-INPUT)
    (asserts! (> (len contact-email) u0) ERR-INVALID-INPUT)
    
    ;; Register provider
    (map-set education-providers provider {
        name: name,
        license-number: license-number,
        contact-email: contact-email,
        website: website,
        address: address,
        specialization: specialization,
        registration-date: current-block,
        verification-status: VERIFICATION-PENDING,
        verification-date: none,
        verified-by: none,
        rating: u0,
        total-students: u0,
        total-courses-offered: u0,
        total-voucher-redemptions: u0,
        total-voucher-value-redeemed: u0,
        is-active: true
    })
    
    ;; Update system statistics
    (var-set total-providers (+ (var-get total-providers) u1))
    
    (ok true)
  )
)

;; Update provider information
(define-public (update-provider-info
    (contact-email (string-ascii 100))
    (website (string-ascii 100))
    (address (string-ascii 200))
    (specialization (string-ascii 100))
  )
  (let (
    (provider tx-sender)
    (existing-provider (unwrap! (map-get? education-providers provider) ERR-PROVIDER-NOT-FOUND))
  )
    ;; Update provider information
    (map-set education-providers provider (merge existing-provider {
        contact-email: contact-email,
        website: website,
        address: address,
        specialization: specialization
    }))
    
    (ok true)
  )
)

;; Verify provider (by authorized verifier)
(define-public (verify-provider
    (provider principal)
    (verification-notes (string-ascii 300))
    (documents-verified bool)
    (accreditation-checked bool)
  )
  (let (
    (verifier tx-sender)
    (current-block stacks-block-height)
    (provider-data (unwrap! (map-get? education-providers provider) ERR-PROVIDER-NOT-FOUND))
    (next-review (+ current-block VERIFICATION-PERIOD))
  )
    ;; Verify caller is authorized
    (asserts! (default-to false (map-get? authorized-verifiers verifier)) ERR-NOT-AUTHORIZED)
    
    ;; Update provider verification status
    (map-set education-providers provider (merge provider-data {
        verification-status: VERIFICATION-VERIFIED,
        verification-date: (some current-block),
        verified-by: (some verifier)
    }))
    
    ;; Record verification details
    (map-set provider-verifications provider {
        verifier: verifier,
        verification-date: current-block,
        verification-notes: verification-notes,
        next-review-date: next-review,
        documents-verified: documents-verified,
        accreditation-checked: accreditation-checked
    })
    
    ;; Update system statistics
    (var-set total-verified-providers (+ (var-get total-verified-providers) u1))
    
    (ok true)
  )
)

;; ===================
;; COURSE FUNCTIONS
;; ===================

;; Create new course offering
(define-public (create-course
    (title (string-ascii 100))
    (description (string-ascii 500))
    (category (string-ascii 20))
    (price uint)
    (duration-hours uint)
    (max-students uint)
    (max-voucher-coverage uint)
    (eligibility-requirements (string-ascii 200))
    (start-date uint)
    (end-date uint)
  )
  (let (
    (provider tx-sender)
    (current-block stacks-block-height)
    (course-id (+ (var-get course-counter) u1))
    (provider-data (unwrap! (map-get? education-providers provider) ERR-PROVIDER-NOT-FOUND))
  )
    ;; Validate provider is verified
    (asserts! (is-eq (get verification-status provider-data) VERIFICATION-VERIFIED) ERR-NOT-VERIFIED)
    
    ;; Validate inputs
    (asserts! (> (len title) u0) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)
    (asserts! (is-valid-course-category category) ERR-INVALID-INPUT)
    (asserts! (>= price MIN-COURSE-PRICE) ERR-INVALID-PRICE)
    (asserts! (<= price MAX-COURSE-PRICE) ERR-INVALID-PRICE)
    (asserts! (> duration-hours u0) ERR-INVALID-INPUT)
    (asserts! (> max-students u0) ERR-INVALID-INPUT)
    (asserts! (<= max-voucher-coverage price) ERR-INVALID-INPUT)
    (asserts! (< start-date end-date) ERR-INVALID-INPUT)
    
    ;; Create course
    (map-set courses course-id {
        provider: provider,
        title: title,
        description: description,
        category: category,
        price: price,
        duration-hours: duration-hours,
        max-students: max-students,
        current-enrollment: u0,
        max-voucher-coverage: max-voucher-coverage,
        eligibility-requirements: eligibility-requirements,
        start-date: start-date,
        end-date: end-date,
        status: COURSE-STATUS-ACTIVE,
        created-at: current-block,
        updated-at: current-block
    })
    
    ;; Link course to provider
    (map-set provider-courses {provider: provider, course-id: course-id} true)
    
    ;; Update counters
    (var-set course-counter course-id)
    (var-set total-courses (+ (var-get total-courses) u1))
    (var-set total-active-courses (+ (var-get total-active-courses) u1))
    
    ;; Update provider statistics
    (map-set education-providers provider (merge provider-data {
        total-courses-offered: (+ (get total-courses-offered provider-data) u1)
    }))
    
    (ok course-id)
  )
)

;; Update course information
(define-public (update-course
    (course-id uint)
    (title (string-ascii 100))
    (description (string-ascii 500))
    (price uint)
    (max-students uint)
    (max-voucher-coverage uint)
    (eligibility-requirements (string-ascii 200))
  )
  (let (
    (provider tx-sender)
    (current-block stacks-block-height)
    (course (unwrap! (map-get? courses course-id) ERR-COURSE-NOT-FOUND))
  )
    ;; Validate ownership
    (asserts! (is-eq provider (get provider course)) ERR-NOT-AUTHORIZED)
    
    ;; Validate inputs
    (asserts! (> (len title) u0) ERR-INVALID-INPUT)
    (asserts! (>= price MIN-COURSE-PRICE) ERR-INVALID-PRICE)
    (asserts! (<= price MAX-COURSE-PRICE) ERR-INVALID-PRICE)
    (asserts! (<= max-voucher-coverage price) ERR-INVALID-INPUT)
    
    ;; Update course
    (map-set courses course-id (merge course {
        title: title,
        description: description,
        price: price,
        max-students: max-students,
        max-voucher-coverage: max-voucher-coverage,
        eligibility-requirements: eligibility-requirements,
        updated-at: current-block
    }))
    
    (ok true)
  )
)

;; Enroll student in course
(define-public (enroll-student
    (course-id uint)
    (student principal)
    (payment-method (string-ascii 20))
    (voucher-id (optional uint))
    (amount-paid uint)
  )
  (let (
    (provider tx-sender)
    (current-block stacks-block-height)
    (course (unwrap! (map-get? courses course-id) ERR-COURSE-NOT-FOUND))
    (provider-data (unwrap! (map-get? education-providers provider) ERR-PROVIDER-NOT-FOUND))
  )
    ;; Validate course ownership
    (asserts! (is-eq provider (get provider course)) ERR-NOT-AUTHORIZED)
    
    ;; Validate course is active and has capacity
    (asserts! (is-eq (get status course) COURSE-STATUS-ACTIVE) ERR-COURSE-INACTIVE)
    (asserts! (< (get current-enrollment course) (get max-students course)) ERR-INVALID-INPUT)
    
    ;; Record enrollment
    (map-set course-enrollments {course-id: course-id, student: student} {
        enrolled-at: current-block,
        payment-method: payment-method,
        voucher-id: voucher-id,
        amount-paid: amount-paid,
        completion-status: "ENROLLED",
        completion-date: none
    })
    
    ;; Update course enrollment count
    (map-set courses course-id (merge course {
        current-enrollment: (+ (get current-enrollment course) u1)
    }))
    
    ;; Update provider statistics
    (map-set education-providers provider (merge provider-data {
        total-students: (+ (get total-students provider-data) u1),
        total-voucher-redemptions: (+ (get total-voucher-redemptions provider-data) 
            (if (is-some voucher-id) u1 u0)),
        total-voucher-value-redeemed: (+ (get total-voucher-value-redeemed provider-data)
            (if (is-some voucher-id) amount-paid u0))
    }))
    
    (ok true)
  )
)

;; Submit provider review
(define-public (submit-provider-review
    (provider-to-review principal)
    (rating uint)
    (review-text (string-ascii 300))
    (course-id (optional uint))
  )
  (let (
    (reviewer tx-sender)
    (current-block stacks-block-height)
    (provider-data (unwrap! (map-get? education-providers provider-to-review) ERR-PROVIDER-NOT-FOUND))
  )
    ;; Validate rating
    (asserts! (>= rating MIN-RATING) ERR-INVALID-INPUT)
    (asserts! (<= rating MAX-RATING) ERR-INVALID-INPUT)
    
    ;; Submit review
    (map-set provider-reviews {provider: provider-to-review, reviewer: reviewer, review-date: current-block} {
        rating: rating,
        review-text: review-text,
        course-id: course-id,
        verified-enrollment: (is-enrolled-in-provider-course reviewer provider-to-review)
    })
    
    ;; Update provider rating (simplified - in practice would calculate average)
    (map-set education-providers provider-to-review (merge provider-data {
        rating: rating ;; In practice, would calculate weighted average
    }))
    
    (ok true)
  )
)

;; ===================
;; READ-ONLY FUNCTIONS
;; ===================

;; Get provider information
(define-read-only (get-provider (provider principal))
  (map-get? education-providers provider)
)

;; Get provider verification details
(define-read-only (get-provider-verification (provider principal))
  (map-get? provider-verifications provider)
)

;; Get course details
(define-read-only (get-course (course-id uint))
  (map-get? courses course-id)
)

;; Check if provider offers course
(define-read-only (provider-offers-course (provider principal) (course-id uint))
  (default-to false (map-get? provider-courses {provider: provider, course-id: course-id}))
)

;; Get enrollment details
(define-read-only (get-enrollment (course-id uint) (student principal))
  (map-get? course-enrollments {course-id: course-id, student: student})
)

;; Get provider review
(define-read-only (get-provider-review (provider principal) (reviewer principal) (review-date uint))
  (map-get? provider-reviews {provider: provider, reviewer: reviewer, review-date: review-date})
)

;; Check if user is authorized verifier
(define-read-only (is-authorized-verifier (verifier principal))
  (default-to false (map-get? authorized-verifiers verifier))
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-providers: (var-get total-providers),
    total-verified-providers: (var-get total-verified-providers),
    total-courses: (var-get total-courses),
    total-active-courses: (var-get total-active-courses),
    current-course-counter: (var-get course-counter)
  }
)

;; ===================
;; PRIVATE FUNCTIONS
;; ===================

;; Validate course category
(define-private (is-valid-course-category (category (string-ascii 20)))
  (or
    (is-eq category CATEGORY-GENERAL)
    (is-eq category CATEGORY-VOCATIONAL)
    (is-eq category CATEGORY-HIGHER-ED)
    (is-eq category CATEGORY-PROFESSIONAL)
    (is-eq category CATEGORY-SPECIAL-NEEDS)
    (is-eq category CATEGORY-CERTIFICATION)
  )
)

;; Check if student is enrolled in any course from provider
(define-private (is-enrolled-in-provider-course (student principal) (provider principal))
  ;; Simplified check - in practice would iterate through courses
  ;; For now, returns true as a placeholder
  true
)
