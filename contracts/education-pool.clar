;; Education Pool Contract - Core functionality for managing education savings pools
;; This contract handles individual pool operations, contributions, and withdrawals

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-pool-not-found (err u101))
(define-constant err-insufficient-balance (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-pool-expired (err u105))
(define-constant err-pool-not-active (err u106))
(define-constant err-withdrawal-pending (err u107))
(define-constant err-already-approved (err u108))
(define-constant err-min-contribution (err u109))
(define-constant err-purpose-required (err u110))

;; Minimum contribution amount (0.1 STX)
(define-constant min-contribution-amount u100000)

;; Pool status constants
(define-constant pool-status-active u1)
(define-constant pool-status-completed u2)
(define-constant pool-status-expired u3)

;; Data Maps

;; Pool information storage
(define-map pools
  { pool-id: uint }
  {
    creator: principal,
    beneficiary: principal,
    beneficiary-name: (string-ascii 50),
    target-amount: uint,
    current-balance: uint,
    creation-block: uint,
    expiration-block: uint,
    status: uint,
    total-contributors: uint,
    total-contributions: uint,
    admin-list: (list 5 principal),
    min-approvals: uint
  }
)

;; Individual contribution records
(define-map contributions
  { pool-id: uint, contributor: principal }
  {
    total-amount: uint,
    contribution-count: uint,
    first-contribution-block: uint,
    last-contribution-block: uint
  }
)

;; Withdrawal request tracking
(define-map withdrawal-requests
  { pool-id: uint, request-id: uint }
  {
    requestor: principal,
    amount: uint,
    purpose: (string-ascii 100),
    request-block: uint,
    status: uint, ;; 0=pending, 1=approved, 2=rejected, 3=completed
    approvals: (list 5 principal),
    approval-count: uint
  }
)

;; Pool activity log for transparency
(define-map activity-log
  { pool-id: uint, activity-id: uint }
  {
    activity-type: (string-ascii 20), ;; "contribution", "withdrawal", "approval"
    actor: principal,
    amount: uint,
    block-height: uint,
    details: (string-ascii 100)
  }
)

;; Data Variables
(define-data-var next-pool-id uint u1)
(define-data-var next-request-id uint u1)
(define-data-var next-activity-id uint u1)
(define-data-var total-pools-created uint u0)
(define-data-var total-funds-pooled uint u0)

;; Helper Functions

;; Check if caller is pool admin
(define-private (is-pool-admin (pool-id uint) (admin principal))
  (match (map-get? pools { pool-id: pool-id })
    pool-data
    (is-some (index-of (get admin-list pool-data) admin))
    false
  )
)

;; Check if pool is active and not expired
(define-private (is-pool-active (pool-id uint))
  (match (map-get? pools { pool-id: pool-id })
    pool-data
    (and
      (is-eq (get status pool-data) pool-status-active)
      (< stacks-block-height (get expiration-block pool-data))
    )
    false
  )
)

;; Log activity for transparency
(define-private (log-activity (pool-id uint) (activity-type (string-ascii 20)) (actor principal) (amount uint) (details (string-ascii 100)))
  (let
    (
      (activity-id (var-get next-activity-id))
    )
    (map-set activity-log
      { pool-id: pool-id, activity-id: activity-id }
      {
        activity-type: activity-type,
        actor: actor,
        amount: amount,
        block-height: stacks-block-height,
        details: details
      }
    )
    (var-set next-activity-id (+ activity-id u1))
    (ok true)
  )
)

;; Public Functions

;; Create a new education pool
(define-public (create-pool 
    (beneficiary-name (string-ascii 50))
    (beneficiary principal)
    (target-amount uint)
    (duration-blocks uint)
    (admin-list (list 5 principal))
    (min-approvals uint)
  )
  (let
    (
      (pool-id (var-get next-pool-id))
      (expiration-block (+ stacks-block-height duration-blocks))
    )
    ;; Validation
    (asserts! (> target-amount u0) err-invalid-amount)
    (asserts! (> duration-blocks u0) err-invalid-amount)
    (asserts! (> min-approvals u0) err-invalid-amount)
    (asserts! (<= min-approvals (len admin-list)) err-invalid-amount)
    
    ;; Create the pool
    (map-set pools
      { pool-id: pool-id }
      {
        creator: tx-sender,
        beneficiary: beneficiary,
        beneficiary-name: beneficiary-name,
        target-amount: target-amount,
        current-balance: u0,
        creation-block: stacks-block-height,
        expiration-block: expiration-block,
        status: pool-status-active,
        total-contributors: u0,
        total-contributions: u0,
        admin-list: admin-list,
        min-approvals: min-approvals
      }
    )
    
    ;; Update counters
    (var-set next-pool-id (+ pool-id u1))
    (var-set total-pools-created (+ (var-get total-pools-created) u1))
    
    ;; Log activity
    (let
      (
        (log-result (log-activity pool-id "creation" tx-sender target-amount beneficiary-name))
      )
      (ok pool-id)
    )
  )
)

;; Contribute to an education pool
(define-public (contribute-to-pool (pool-id uint) (amount uint))
  (let
    (
      (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) err-pool-not-found))
      (existing-contribution (map-get? contributions { pool-id: pool-id, contributor: tx-sender }))
    )
    ;; Validation
    (asserts! (is-pool-active pool-id) err-pool-not-active)
    (asserts! (>= amount min-contribution-amount) err-min-contribution)
    
    ;; Process the contribution
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update contribution record
    (match existing-contribution
      prev-contrib
      ;; Update existing contributor
      (map-set contributions
        { pool-id: pool-id, contributor: tx-sender }
        {
          total-amount: (+ (get total-amount prev-contrib) amount),
          contribution-count: (+ (get contribution-count prev-contrib) u1),
          first-contribution-block: (get first-contribution-block prev-contrib),
          last-contribution-block: stacks-block-height
        }
      )
      ;; New contributor
      (begin
        (map-set contributions
          { pool-id: pool-id, contributor: tx-sender }
          {
            total-amount: amount,
            contribution-count: u1,
            first-contribution-block: stacks-block-height,
            last-contribution-block: stacks-block-height
          }
        )
        ;; Increment total contributors if this is a new contributor
        (map-set pools
          { pool-id: pool-id }
          (merge pool-data { total-contributors: (+ (get total-contributors pool-data) u1) })
        )
      )
    )
    
    ;; Update pool totals
    (map-set pools
      { pool-id: pool-id }
      (merge pool-data {
        current-balance: (+ (get current-balance pool-data) amount),
        total-contributions: (+ (get total-contributions pool-data) u1)
      })
    )
    
    ;; Update global stats
    (var-set total-funds-pooled (+ (var-get total-funds-pooled) amount))
    
    ;; Log activity
    (let
      (
        (log-result (log-activity pool-id "contribution" tx-sender amount "funds added"))
      )
      (ok true)
    )
  )
)

;; Request withdrawal from pool
(define-public (request-withdrawal 
    (pool-id uint) 
    (amount uint) 
    (purpose (string-ascii 100))
  )
  (let
    (
      (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) err-pool-not-found))
      (request-id (var-get next-request-id))
    )
    ;; Validation
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= amount (get current-balance pool-data)) err-insufficient-balance)
    (asserts! (> (len purpose) u0) err-purpose-required)
    (asserts! (or (is-eq tx-sender (get beneficiary pool-data)) 
                  (is-pool-admin pool-id tx-sender)) err-unauthorized)
    
    ;; Create withdrawal request
    (map-set withdrawal-requests
      { pool-id: pool-id, request-id: request-id }
      {
        requestor: tx-sender,
        amount: amount,
        purpose: purpose,
        request-block: stacks-block-height,
        status: u0, ;; pending
        approvals: (list),
        approval-count: u0
      }
    )
    
    ;; Update counter
    (var-set next-request-id (+ request-id u1))
    
    ;; Log activity
    (let
      (
        (log-result (log-activity pool-id "withdrawal-request" tx-sender amount purpose))
      )
      (ok request-id)
    )
  )
)

;; Approve withdrawal request (admin function)
(define-public (approve-withdrawal (pool-id uint) (request-id uint))
  (let
    (
      (pool-data (unwrap! (map-get? pools { pool-id: pool-id }) err-pool-not-found))
      (request-data (unwrap! (map-get? withdrawal-requests { pool-id: pool-id, request-id: request-id }) err-pool-not-found))
    )
    ;; Validation
    (asserts! (is-pool-admin pool-id tx-sender) err-unauthorized)
    (asserts! (is-eq (get status request-data) u0) err-withdrawal-pending) ;; must be pending
    (asserts! (is-none (index-of (get approvals request-data) tx-sender)) err-already-approved)
    
    ;; Add approval
    (let
      (
        (new-approvals (unwrap! (as-max-len? (append (get approvals request-data) tx-sender) u5) err-invalid-amount))
        (new-approval-count (+ (get approval-count request-data) u1))
      )
      
      ;; Update request with new approval
      (map-set withdrawal-requests
        { pool-id: pool-id, request-id: request-id }
        (merge request-data {
          approvals: new-approvals,
          approval-count: new-approval-count
        })
      )
      
      ;; Check if we have enough approvals to process
      (if (>= new-approval-count (get min-approvals pool-data))
        ;; Process the withdrawal
        (begin
          ;; Transfer funds to beneficiary
          (try! (as-contract (stx-transfer? (get amount request-data) tx-sender (get beneficiary pool-data))))
          
          ;; Update request status to completed
          (map-set withdrawal-requests
            { pool-id: pool-id, request-id: request-id }
            (merge request-data { status: u3 }) ;; completed
          )
          
          ;; Update pool balance
          (map-set pools
            { pool-id: pool-id }
            (merge pool-data { current-balance: (- (get current-balance pool-data) (get amount request-data)) })
          )
          
          ;; Log completion
          (let
            (
              (log-result (log-activity pool-id "withdrawal" (get beneficiary pool-data) (get amount request-data) (get purpose request-data)))
            )
            (ok "withdrawal-completed")
          )
        )
        ;; Just log the approval
        (let
          (
            (log-result (log-activity pool-id "approval" tx-sender u0 "withdrawal approved"))
          )
          (ok "approval-added")
        )
      )
    )
  )
)

;; Read-only Functions

;; Get pool information
(define-read-only (get-pool (pool-id uint))
  (map-get? pools { pool-id: pool-id })
)

;; Get contribution information
(define-read-only (get-contribution (pool-id uint) (contributor principal))
  (map-get? contributions { pool-id: pool-id, contributor: contributor })
)

;; Get withdrawal request
(define-read-only (get-withdrawal-request (pool-id uint) (request-id uint))
  (map-get? withdrawal-requests { pool-id: pool-id, request-id: request-id })
)

;; Get activity log entry
(define-read-only (get-activity (pool-id uint) (activity-id uint))
  (map-get? activity-log { pool-id: pool-id, activity-id: activity-id })
)

;; Get pool statistics
(define-read-only (get-pool-stats (pool-id uint))
  (match (map-get? pools { pool-id: pool-id })
    pool-data
    (ok {
      target-progress: (if (> (get target-amount pool-data) u0)
                        (* (/ (get current-balance pool-data) (get target-amount pool-data)) u100)
                        u0),
      days-remaining: (if (> (get expiration-block pool-data) stacks-block-height)
                       (- (get expiration-block pool-data) stacks-block-height)
                       u0),
      is-active: (is-pool-active pool-id),
      total-contributors: (get total-contributors pool-data),
      total-contributions: (get total-contributions pool-data)
    })
    err-pool-not-found
  )
)

;; Get global contract statistics
(define-read-only (get-contract-stats)
  {
    total-pools-created: (var-get total-pools-created),
    total-funds-pooled: (var-get total-funds-pooled),
    next-pool-id: (var-get next-pool-id)
  }
)

