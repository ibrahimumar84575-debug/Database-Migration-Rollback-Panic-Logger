;; title: forgot-to-backup-database-heart-rate-spike
;; version: 1.0.0
;; summary: Tracks physiological responses during database migration panic moments
;; description: A smart contract that logs heart rate spikes and panic incidents when
;;              database administrators realize they forgot to backup before migration

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-INVALID-HEART-RATE (err u101))
(define-constant ERR-INVALID-SEVERITY (err u102))
(define-constant ERR-INCIDENT-NOT-FOUND (err u103))
(define-constant ERR-ALREADY-RESOLVED (err u104))
(define-constant ERR-DESCRIPTION-TOO-LONG (err u105))
(define-constant ERR-LESSON-TOO-LONG (err u106))

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-DESCRIPTION-LENGTH u500)
(define-constant MAX-LESSON-LENGTH u300)
(define-constant MIN-HEART-RATE u40)
(define-constant MAX-HEART-RATE u250)
(define-constant MIN-SEVERITY u1)
(define-constant MAX-SEVERITY u10)

;; Data variables
(define-data-var incident-counter uint u0)
(define-data-var total-incidents uint u0)
(define-data-var highest-heart-rate uint u0)
(define-data-var contract-paused bool false)

;; Data maps
(define-map incidents
  uint
  {
    reporter: principal,
    heart-rate: uint,
    description: (string-ascii 500),
    severity: uint,
    timestamp: uint,
    resolved: bool,
    recovery-action: (optional (string-ascii 300)),
    lesson-learned: (optional (string-ascii 300))
  }
)

(define-map user-incident-count
  principal
  uint
)

(define-map user-total-panic-score
  principal
  uint
)

(define-map incident-votes
  uint
  uint
)

(define-map user-voted
  { incident-id: uint, voter: principal }
  bool
)

;; Private functions
(define-private (calculate-panic-score (heart-rate uint) (severity uint))
  (+ (* heart-rate u2) (* severity u10))
)

(define-private (is-valid-heart-rate (rate uint))
  (and (>= rate MIN-HEART-RATE) (<= rate MAX-HEART-RATE))
)

(define-private (is-valid-severity (severity uint))
  (and (>= severity MIN-SEVERITY) (<= severity MAX-SEVERITY))
)

(define-private (is-valid-string-length (str (string-ascii 500)) (max-len uint))
  (<= (len str) max-len)
)

(define-private (update-user-stats (user principal) (panic-score uint))
  (begin
    (map-set user-incident-count
      user
      (+ (default-to u0 (map-get? user-incident-count user)) u1)
    )
    (map-set user-total-panic-score
      user
      (+ (default-to u0 (map-get? user-total-panic-score user)) panic-score)
    )
    true
  )
)

;; Public functions
(define-public (log-incident (heart-rate uint) (description (string-ascii 500)) (severity uint))
  (let
    (
      (incident-id (+ (var-get incident-counter) u1))
      (panic-score (calculate-panic-score heart-rate severity))
    )
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    (asserts! (is-valid-heart-rate heart-rate) ERR-INVALID-HEART-RATE)
    (asserts! (is-valid-severity severity) ERR-INVALID-SEVERITY)
    (asserts! (is-valid-string-length description MAX-DESCRIPTION-LENGTH) ERR-DESCRIPTION-TOO-LONG)
    
    (map-set incidents
      incident-id
      {
        reporter: tx-sender,
        heart-rate: heart-rate,
        description: description,
        severity: severity,
        timestamp: stacks-block-height,
        resolved: false,
        recovery-action: none,
        lesson-learned: none
      }
    )
    
    (var-set incident-counter incident-id)
    (var-set total-incidents (+ (var-get total-incidents) u1))
    
    (if (> heart-rate (var-get highest-heart-rate))
      (var-set highest-heart-rate heart-rate)
      true
    )
    
    (update-user-stats tx-sender panic-score)
    
    (ok incident-id)
  )
)

(define-public (resolve-incident (incident-id uint) (recovery-action (string-ascii 300)) (lesson-learned (string-ascii 300)))
  (let
    (
      (incident (unwrap! (map-get? incidents incident-id) ERR-INCIDENT-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get reporter incident)) ERR-UNAUTHORIZED)
    (asserts! (not (get resolved incident)) ERR-ALREADY-RESOLVED)
    (asserts! (is-valid-string-length recovery-action MAX-LESSON-LENGTH) ERR-LESSON-TOO-LONG)
    (asserts! (is-valid-string-length lesson-learned MAX-LESSON-LENGTH) ERR-LESSON-TOO-LONG)
    
    (map-set incidents
      incident-id
      (merge incident {
        resolved: true,
        recovery-action: (some recovery-action),
        lesson-learned: (some lesson-learned)
      })
    )
    
    (ok true)
  )
)

(define-public (vote-for-worst-incident (incident-id uint))
  (let
    (
      (incident (unwrap! (map-get? incidents incident-id) ERR-INCIDENT-NOT-FOUND))
      (has-voted (default-to false (map-get? user-voted { incident-id: incident-id, voter: tx-sender })))
    )
    (asserts! (not has-voted) ERR-UNAUTHORIZED)
    
    (map-set incident-votes
      incident-id
      (+ (default-to u0 (map-get? incident-votes incident-id)) u1)
    )
    
    (map-set user-voted
      { incident-id: incident-id, voter: tx-sender }
      true
    )
    
    (ok true)
  )
)

(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set contract-paused (not (var-get contract-paused)))
    (ok (var-get contract-paused))
  )
)

;; Read-only functions
(define-read-only (get-incident (incident-id uint))
  (ok (map-get? incidents incident-id))
)

(define-read-only (get-user-incident-count (user principal))
  (ok (default-to u0 (map-get? user-incident-count user)))
)

(define-read-only (get-user-total-panic-score (user principal))
  (ok (default-to u0 (map-get? user-total-panic-score user)))
)

(define-read-only (get-user-average-panic-score (user principal))
  (let
    (
      (total-score (default-to u0 (map-get? user-total-panic-score user)))
      (incident-count (default-to u0 (map-get? user-incident-count user)))
    )
    (if (is-eq incident-count u0)
      (ok u0)
      (ok (/ total-score incident-count))
    )
  )
)

(define-read-only (get-total-incidents)
  (ok (var-get total-incidents))
)

(define-read-only (get-highest-heart-rate)
  (ok (var-get highest-heart-rate))
)

(define-read-only (get-incident-votes (incident-id uint))
  (ok (default-to u0 (map-get? incident-votes incident-id)))
)

(define-read-only (has-user-voted (incident-id uint) (user principal))
  (ok (default-to false (map-get? user-voted { incident-id: incident-id, voter: user })))
)

(define-read-only (is-contract-paused)
  (ok (var-get contract-paused))
)

(define-read-only (get-incident-panic-score (incident-id uint))
  (match (map-get? incidents incident-id)
    incident (ok (calculate-panic-score (get heart-rate incident) (get severity incident)))
    ERR-INCIDENT-NOT-FOUND
  )
)

