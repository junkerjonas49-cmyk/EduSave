;; Pool Manager Contract - Administrative functionality for EduSave system
;; This contract manages pool directory, templates, and system-wide operations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-input (err u203))
(define-constant err-already-exists (err u204))
(define-constant err-template-limit (err u205))
(define-constant err-pool-limit (err u206))
(define-constant err-invalid-fee (err u207))

;; System limits
(define-constant max-pool-templates u20)
(define-constant max-pools-per-user u10)
(define-constant max-pool-name-length u50)
(define-constant max-pool-description-length u200)

;; Fee structure (in micro-STX)
(define-constant pool-creation-fee u1000000) ;; 1 STX
(define-constant template-creation-fee u500000) ;; 0.5 STX

;; Pool template categories
(define-constant category-college u1)
(define-constant category-school-supplies u2)
(define-constant category-tutoring u3)
(define-constant category-emergency u4)
(define-constant category-general u5)

;; Data Maps

;; Pool directory - tracks all pools across the system
(define-map pool-directory
  { pool-id: uint }
  {
    creator: principal,
    beneficiary: principal,
    pool-name: (string-ascii 50),
    pool-description: (string-ascii 200),
    category: uint,
    target-amount: uint,
    current-balance: uint,
    creation-timestamp: uint,
    expiration-timestamp: uint,
    is-active: bool,
    is-featured: bool,
    template-id: (optional uint)
  }
)

;; Pool templates for easy creation
(define-map pool-templates
  { template-id: uint }
  {
    creator: principal,
    template-name: (string-ascii 50),
    template-description: (string-ascii 200),
    category: uint,
    suggested-target: uint,
    suggested-duration: uint,
    min-contribution: uint,
    default-admin-count: uint,
    usage-count: uint,
    is-public: bool,
    creation-timestamp: uint
  }
)

;; User pool tracking
(define-map user-pools
  { user: principal }
  {
    created-pools: (list 10 uint),
    contributed-pools: (list 20 uint),
    total-created: uint,
    total-contributed: uint,
    total-contribution-amount: uint,
    member-since: uint
  }
)

;; System statistics and metrics
(define-map system-metrics
  { metric-name: (string-ascii 20) }
  {
    value: uint,
    last-updated: uint
  }
)

;; Featured pools for promotion
(define-map featured-pools
  { slot: uint }
  {
    pool-id: uint,
    feature-reason: (string-ascii 100),
    featured-by: principal,
    feature-timestamp: uint,
    expires-at: uint
  }
)

;; Admin permissions
(define-map admin-permissions
  { admin: principal }
  {
    can-feature-pools: bool,
    can-create-templates: bool,
    can-moderate: bool,
    granted-by: principal,
    granted-at: uint
  }
)

;; Data Variables
(define-data-var next-template-id uint u1)
(define-data-var total-system-pools uint u0)
(define-data-var total-system-contributions uint u0)
(define-data-var total-system-value uint u0)
(define-data-var system-fee-balance uint u0)
(define-data-var next-featured-slot uint u1)

;; Helper Functions

;; Check if user is system admin
(define-private (is-system-admin (user principal))
  (or
    (is-eq user contract-owner)
    (is-some (map-get? admin-permissions { admin: user }))
  )
)

;; Check if user can create templates
(define-private (can-create-templates (user principal))
  (or
    (is-eq user contract-owner)
    (match (map-get? admin-permissions { admin: user })
      perms (get can-create-templates perms)
      false
    )
  )
)

;; Update system metric
(define-private (update-metric (metric-name (string-ascii 20)) (new-value uint))
  (begin
    (map-set system-metrics
      { metric-name: metric-name }
      {
        value: new-value,
        last-updated: stacks-block-height
      }
    )
    true
  )
)

;; Validate pool category
(define-private (is-valid-category (category uint))
  (and
    (>= category category-college)
    (<= category category-general)
  )
)

;; Public Functions

;; Register a new pool in the directory
(define-public (register-pool
    (pool-id uint)
    (creator principal)
    (beneficiary principal)
    (pool-name (string-ascii 50))
    (pool-description (string-ascii 200))
    (category uint)
    (target-amount uint)
    (duration-blocks uint)
    (template-id (optional uint))
  )
  (let
    (
      (user-data (default-to
        {
          created-pools: (list),
          contributed-pools: (list),
          total-created: u0,
          total-contributed: u0,
          total-contribution-amount: u0,
          member-since: stacks-block-height
        }
        (map-get? user-pools { user: creator })
      ))
    )
    ;; Validation
    (asserts! (is-valid-category category) err-invalid-input)
    (asserts! (> target-amount u0) err-invalid-input)
    (asserts! (> duration-blocks u0) err-invalid-input)
    (asserts! (<= (len pool-name) max-pool-name-length) err-invalid-input)
    (asserts! (<= (len pool-description) max-pool-description-length) err-invalid-input)
    (asserts! (< (get total-created user-data) max-pools-per-user) err-pool-limit)
    
    ;; Collect creation fee
    (try! (stx-transfer? pool-creation-fee creator (as-contract tx-sender)))
    (var-set system-fee-balance (+ (var-get system-fee-balance) pool-creation-fee))
    
    ;; Register pool in directory
    (map-set pool-directory
      { pool-id: pool-id }
      {
        creator: creator,
        beneficiary: beneficiary,
        pool-name: pool-name,
        pool-description: pool-description,
        category: category,
        target-amount: target-amount,
        current-balance: u0,
        creation-timestamp: stacks-block-height,
        expiration-timestamp: (+ stacks-block-height duration-blocks),
        is-active: true,
        is-featured: false,
        template-id: template-id
      }
    )
    
    ;; Update user record
    (map-set user-pools
      { user: creator }
      (merge user-data {
        created-pools: (unwrap! (as-max-len? (append (get created-pools user-data) pool-id) u10) err-pool-limit),
        total-created: (+ (get total-created user-data) u1)
      })
    )
    
    ;; Update template usage if applicable
    (match template-id
      tid
      (match (map-get? pool-templates { template-id: tid })
        template-data
        (map-set pool-templates
          { template-id: tid }
          (merge template-data { usage-count: (+ (get usage-count template-data) u1) })
        )
        true
      )
      true
    )
    
    ;; Update system statistics
    (var-set total-system-pools (+ (var-get total-system-pools) u1))
    (update-metric "total-pools" (var-get total-system-pools))
    
    (ok pool-id)
  )
)

;; Create a new pool template
(define-public (create-pool-template
    (template-name (string-ascii 50))
    (template-description (string-ascii 200))
    (category uint)
    (suggested-target uint)
    (suggested-duration uint)
    (min-contribution uint)
    (default-admin-count uint)
    (is-public bool)
  )
  (let
    (
      (template-id (var-get next-template-id))
    )
    ;; Validation
    (asserts! (can-create-templates tx-sender) err-unauthorized)
    (asserts! (is-valid-category category) err-invalid-input)
    (asserts! (> suggested-target u0) err-invalid-input)
    (asserts! (> suggested-duration u0) err-invalid-input)
    (asserts! (> min-contribution u0) err-invalid-input)
    (asserts! (and (> default-admin-count u0) (<= default-admin-count u5)) err-invalid-input)
    
    ;; Check template limit
    (asserts! (< template-id max-pool-templates) err-template-limit)
    
    ;; Collect template creation fee if not contract owner
    (if (not (is-eq tx-sender contract-owner))
      (begin
        (try! (stx-transfer? template-creation-fee tx-sender (as-contract tx-sender)))
        (var-set system-fee-balance (+ (var-get system-fee-balance) template-creation-fee))
      )
      true
    )
    
    ;; Create template
    (map-set pool-templates
      { template-id: template-id }
      {
        creator: tx-sender,
        template-name: template-name,
        template-description: template-description,
        category: category,
        suggested-target: suggested-target,
        suggested-duration: suggested-duration,
        min-contribution: min-contribution,
        default-admin-count: default-admin-count,
        usage-count: u0,
        is-public: is-public,
        creation-timestamp: stacks-block-height
      }
    )
    
    ;; Update counter
    (var-set next-template-id (+ template-id u1))
    
    (ok template-id)
  )
)

;; Update pool balance (called by education-pool contract)
(define-public (update-pool-balance (pool-id uint) (new-balance uint))
  (match (map-get? pool-directory { pool-id: pool-id })
    pool-info
    (begin
      (map-set pool-directory
        { pool-id: pool-id }
        (merge pool-info { current-balance: new-balance })
      )
      (ok true)
    )
    err-not-found
  )
)

;; Feature a pool (admin function)
(define-public (feature-pool
    (pool-id uint)
    (reason (string-ascii 100))
    (duration-blocks uint)
  )
  (let
    (
      (slot (var-get next-featured-slot))
    )
    ;; Validation
    (asserts! (is-system-admin tx-sender) err-unauthorized)
    (asserts! (is-some (map-get? pool-directory { pool-id: pool-id })) err-not-found)
    (asserts! (> duration-blocks u0) err-invalid-input)
    
    ;; Feature the pool
    (map-set featured-pools
      { slot: slot }
      {
        pool-id: pool-id,
        feature-reason: reason,
        featured-by: tx-sender,
        feature-timestamp: stacks-block-height,
        expires-at: (+ stacks-block-height duration-blocks)
      }
    )
    
    ;; Update pool as featured
    (match (map-get? pool-directory { pool-id: pool-id })
      pool-info
      (map-set pool-directory
        { pool-id: pool-id }
        (merge pool-info { is-featured: true })
      )
      false
    )
    
    ;; Update counter
    (var-set next-featured-slot (+ slot u1))
    
    (ok slot)
  )
)

;; Grant admin permissions (owner only)
(define-public (grant-admin-permissions
    (new-admin principal)
    (can-feature bool)
    (can-template bool)
    (can-moderate bool)
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set admin-permissions
      { admin: new-admin }
      {
        can-feature-pools: can-feature,
        can-create-templates: can-template,
        can-moderate: can-moderate,
        granted-by: tx-sender,
        granted-at: stacks-block-height
      }
    )
    
    (ok true)
  )
)

;; Record user contribution (for tracking)
(define-public (record-contribution
    (contributor principal)
    (pool-id uint)
    (amount uint)
  )
  (let
    (
      (user-data (default-to
        {
          created-pools: (list),
          contributed-pools: (list),
          total-created: u0,
          total-contributed: u0,
          total-contribution-amount: u0,
          member-since: stacks-block-height
        }
        (map-get? user-pools { user: contributor })
      ))
    )
    ;; Update user contribution record
    (map-set user-pools
      { user: contributor }
      (merge user-data {
        contributed-pools: (if (is-none (index-of (get contributed-pools user-data) pool-id))
                            (unwrap! (as-max-len? (append (get contributed-pools user-data) pool-id) u20) err-pool-limit)
                            (get contributed-pools user-data)),
        total-contributed: (+ (get total-contributed user-data) u1),
        total-contribution-amount: (+ (get total-contribution-amount user-data) amount)
      })
    )
    
    ;; Update system totals
    (var-set total-system-contributions (+ (var-get total-system-contributions) u1))
    (var-set total-system-value (+ (var-get total-system-value) amount))
    
    ;; Update metrics
    (update-metric "total-contributions" (var-get total-system-contributions))
    (update-metric "total-value" (var-get total-system-value))
    
    (ok true)
  )
)

;; Read-only Functions

;; Get pool from directory
(define-read-only (get-pool-info (pool-id uint))
  (map-get? pool-directory { pool-id: pool-id })
)

;; Get pool template
(define-read-only (get-template (template-id uint))
  (map-get? pool-templates { template-id: template-id })
)

;; Get user pool data
(define-read-only (get-user-data (user principal))
  (map-get? user-pools { user: user })
)

;; Get featured pool
(define-read-only (get-featured-pool (slot uint))
  (map-get? featured-pools { slot: slot })
)

;; Get system metric
(define-read-only (get-metric (metric-name (string-ascii 20)))
  (map-get? system-metrics { metric-name: metric-name })
)

;; Get pools by category
(define-read-only (get-pools-by-category (category uint))
  (ok category) ;; Simplified - would need iteration in full implementation
)

;; Get active pools count
(define-read-only (get-active-pools-count)
  (var-get total-system-pools)
)

;; Get system statistics
(define-read-only (get-system-stats)
  {
    total-pools: (var-get total-system-pools),
    total-contributions: (var-get total-system-contributions),
    total-value: (var-get total-system-value),
    fee-balance: (var-get system-fee-balance),
    next-template-id: (var-get next-template-id)
  }
)

;; Get popular templates (by usage)
(define-read-only (get-popular-templates)
  ;; Simplified - would return sorted list by usage count in full implementation
  (ok "popular-templates-placeholder")
)

;; Check if user can perform action
(define-read-only (check-permissions (user principal) (action (string-ascii 20)))
  (if (is-eq action "feature-pools")
    (or (is-eq user contract-owner)
        (match (map-get? admin-permissions { admin: user })
          perms (get can-feature-pools perms)
          false))
    (if (is-eq action "create-templates")
      (or (is-eq user contract-owner)
          (match (map-get? admin-permissions { admin: user })
            perms (get can-create-templates perms)
            false))
      (if (is-eq action "moderate")
        (or (is-eq user contract-owner)
            (match (map-get? admin-permissions { admin: user })
              perms (get can-moderate perms)
              false))
        false))))

;; Get fee structure
(define-read-only (get-fee-structure)
  {
    pool-creation-fee: pool-creation-fee,
    template-creation-fee: template-creation-fee,
    current-fee-balance: (var-get system-fee-balance)
  }
)

