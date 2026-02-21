;; title: down-migration-never-tested-surprise
;; version: 1.0.0
;; summary: Documents failed rollback attempts and migration disasters
;; description: A smart contract that tracks and analyzes failed rollback scenarios,
;;              capturing the chaos when down-migration scripts fail in production

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-INVALID-IMPACT (err u201))
(define-constant ERR-FAILURE-NOT-FOUND (err u202))
(define-constant ERR-ALREADY-RESOLVED (err u203))
(define-constant ERR-EMPTY-ERROR-MESSAGE (err u204))
(define-constant ERR-MESSAGE-TOO-LONG (err u205))
(define-constant ERR-INVALID-DOWNTIME (err u206))
(define-constant ERR-CANNOT-AWARD-SELF (err u207))

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-ERROR-MESSAGE-LENGTH u600)
(define-constant MAX-RESOLUTION-LENGTH u400)
(define-constant MAX-POSTMORTEM-LENGTH u1000)
(define-constant MIN-IMPACT u1)
(define-constant MAX-IMPACT u10)
(define-constant MAX-DOWNTIME-MINUTES u43200) ;; 30 days

;; Data variables
(define-data-var failure-counter uint u0)
(define-data-var total-failures uint u0)
(define-data-var total-downtime-minutes uint u0)
(define-data-var worst-failure-id uint u0)
(define-data-var contract-active bool true)

;; Data maps
(define-map rollback-failures
  uint
  {
    reporter: principal,
    error-message: (string-ascii 600),
    impact-level: uint,
    downtime-minutes: uint,
    timestamp: uint,
    resolved: bool,
    resolution-summary: (optional (string-ascii 400)),
    postmortem: (optional (string-ascii 1000)),
    affected-tables: uint,
    data-loss-occurred: bool
  }
)

(define-map user-failure-count
  principal
  uint
)

(define-map user-survival-score
  principal
  uint
)

(define-map failure-severity-score
  uint
  uint
)

(define-map disaster-badge-holders
  principal
  uint
)

(define-map failure-helpers
  { failure-id: uint, helper: principal }
  bool
)

;; Private functions
(define-private (calculate-severity-score (impact uint) (downtime uint) (tables uint) (data-loss bool))
  (let
    (
      (base-score (* impact downtime))
      (table-multiplier (if (> tables u10) u3 (if (> tables u5) u2 u1)))
      (data-loss-penalty (if data-loss u1000 u0))
    )
    (+ (* base-score table-multiplier) data-loss-penalty)
  )
)

(define-private (is-valid-impact (impact uint))
  (and (>= impact MIN-IMPACT) (<= impact MAX-IMPACT))
)

(define-private (is-valid-downtime (minutes uint))
  (and (> minutes u0) (<= minutes MAX-DOWNTIME-MINUTES))
)

(define-private (is-valid-message-length (msg (string-ascii 600)) (max-len uint))
  (and (> (len msg) u0) (<= (len msg) max-len))
)

(define-private (update-user-failure-stats (user principal) (severity uint))
  (begin
    (map-set user-failure-count
      user
      (+ (default-to u0 (map-get? user-failure-count user)) u1)
    )
    (map-set user-survival-score
      user
      (+ (default-to u0 (map-get? user-survival-score user)) severity)
    )
    true
  )
)

(define-private (check-disaster-badge (severity uint) (user principal))
  (if (> severity u5000)
    (map-set disaster-badge-holders
      user
      (+ (default-to u0 (map-get? disaster-badge-holders user)) u1)
    )
    true
  )
)

;; Public functions
(define-public (record-failure 
    (error-message (string-ascii 600)) 
    (impact-level uint) 
    (downtime-minutes uint)
    (affected-tables uint)
    (data-loss-occurred bool))
  (let
    (
      (failure-id (+ (var-get failure-counter) u1))
      (severity (calculate-severity-score impact-level downtime-minutes affected-tables data-loss-occurred))
    )
    (asserts! (var-get contract-active) ERR-UNAUTHORIZED)
    (asserts! (is-valid-impact impact-level) ERR-INVALID-IMPACT)
    (asserts! (is-valid-downtime downtime-minutes) ERR-INVALID-DOWNTIME)
    (asserts! (is-valid-message-length error-message MAX-ERROR-MESSAGE-LENGTH) ERR-MESSAGE-TOO-LONG)
    
    (map-set rollback-failures
      failure-id
      {
        reporter: tx-sender,
        error-message: error-message,
        impact-level: impact-level,
        downtime-minutes: downtime-minutes,
        timestamp: stacks-block-height,
        resolved: false,
        resolution-summary: none,
        postmortem: none,
        affected-tables: affected-tables,
        data-loss-occurred: data-loss-occurred
      }
    )
    
    (map-set failure-severity-score failure-id severity)
    
    (var-set failure-counter failure-id)
    (var-set total-failures (+ (var-get total-failures) u1))
    (var-set total-downtime-minutes (+ (var-get total-downtime-minutes) downtime-minutes))
    
    ;; Track worst failure
    (if (> severity (default-to u0 (map-get? failure-severity-score (var-get worst-failure-id))))
      (var-set worst-failure-id failure-id)
      true
    )
    
    (update-user-failure-stats tx-sender severity)
    (check-disaster-badge severity tx-sender)
    
    (ok failure-id)
  )
)

(define-public (resolve-failure 
    (failure-id uint) 
    (resolution-summary (string-ascii 400)) 
    (postmortem (string-ascii 1000)))
  (let
    (
      (failure (unwrap! (map-get? rollback-failures failure-id) ERR-FAILURE-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get reporter failure)) ERR-UNAUTHORIZED)
    (asserts! (not (get resolved failure)) ERR-ALREADY-RESOLVED)
    (asserts! (> (len resolution-summary) u0) ERR-EMPTY-ERROR-MESSAGE)
    (asserts! (<= (len resolution-summary) MAX-RESOLUTION-LENGTH) ERR-MESSAGE-TOO-LONG)
    (asserts! (> (len postmortem) u0) ERR-EMPTY-ERROR-MESSAGE)
    (asserts! (<= (len postmortem) MAX-POSTMORTEM-LENGTH) ERR-MESSAGE-TOO-LONG)
    
    (map-set rollback-failures
      failure-id
      (merge failure {
        resolved: true,
        resolution-summary: (some resolution-summary),
        postmortem: (some postmortem)
      })
    )
    
    (ok true)
  )
)

(define-public (acknowledge-help (failure-id uint) (helper principal))
  (let
    (
      (failure (unwrap! (map-get? rollback-failures failure-id) ERR-FAILURE-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get reporter failure)) ERR-UNAUTHORIZED)
    (asserts! (not (is-eq helper tx-sender)) ERR-CANNOT-AWARD-SELF)
    
    (map-set failure-helpers
      { failure-id: failure-id, helper: helper }
      true
    )
    
    (map-set user-survival-score
      helper
      (+ (default-to u0 (map-get? user-survival-score helper)) u100)
    )
    
    (ok true)
  )
)

(define-public (toggle-contract-active)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set contract-active (not (var-get contract-active)))
    (ok (var-get contract-active))
  )
)

;; Read-only functions
(define-read-only (get-failure (failure-id uint))
  (ok (map-get? rollback-failures failure-id))
)

(define-read-only (get-failure-severity (failure-id uint))
  (ok (map-get? failure-severity-score failure-id))
)

(define-read-only (get-user-failure-count (user principal))
  (ok (default-to u0 (map-get? user-failure-count user)))
)

(define-read-only (get-user-survival-score (user principal))
  (ok (default-to u0 (map-get? user-survival-score user)))
)

(define-read-only (get-user-disaster-badges (user principal))
  (ok (default-to u0 (map-get? disaster-badge-holders user)))
)

(define-read-only (get-total-failures)
  (ok (var-get total-failures))
)

(define-read-only (get-total-downtime)
  (ok (var-get total-downtime-minutes))
)

(define-read-only (get-average-downtime)
  (let
    (
      (total-down (var-get total-downtime-minutes))
      (total-fails (var-get total-failures))
    )
    (if (is-eq total-fails u0)
      (ok u0)
      (ok (/ total-down total-fails))
    )
  )
)

(define-read-only (get-worst-failure-id)
  (ok (var-get worst-failure-id))
)

(define-read-only (is-contract-active)
  (ok (var-get contract-active))
)

(define-read-only (has-helped (failure-id uint) (helper principal))
  (ok (default-to false (map-get? failure-helpers { failure-id: failure-id, helper: helper })))
)

(define-read-only (get-user-average-severity (user principal))
  (let
    (
      (total-severity (default-to u0 (map-get? user-survival-score user)))
      (failure-count (default-to u0 (map-get? user-failure-count user)))
    )
    (if (is-eq failure-count u0)
      (ok u0)
      (ok (/ total-severity failure-count))
    )
  )
)

(define-read-only (is-disaster-level (failure-id uint))
  (match (map-get? failure-severity-score failure-id)
    severity (ok (> severity u5000))
    (ok false)
  )
)

