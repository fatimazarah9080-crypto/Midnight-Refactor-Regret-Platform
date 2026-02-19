;; Rollback Humiliation Tracker Smart Contract
;; Documents and broadcasts emergency rollbacks and production incidents

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-ROLLBACK-NOT-FOUND (err u201))
(define-constant ERR-INVALID-SEVERITY (err u202))
(define-constant ERR-ALREADY-ACKNOWLEDGED (err u203))
(define-constant ERR-INVALID-STATUS (err u204))
(define-constant ERR-LESSON-NOT-FOUND (err u205))

;; Severity levels
(define-constant SEVERITY-LOW u1)
(define-constant SEVERITY-MEDIUM u2)
(define-constant SEVERITY-HIGH u3)
(define-constant SEVERITY-CRITICAL u4)
(define-constant SEVERITY-CATASTROPHIC u5)

;; Status constants
(define-constant STATUS-REPORTED u1)
(define-constant STATUS-ACKNOWLEDGED u2)
(define-constant STATUS-RESOLVED u3)
(define-constant STATUS-LESSON-LEARNED u4)

;; Data Variables
(define-data-var rollback-counter uint u0)
(define-data-var total-rollbacks uint u0)
(define-data-var critical-incidents uint u0)
(define-data-var total-downtime-minutes uint u0)

;; Data Maps
(define-map rollbacks
  uint
  {
    reporter: principal,
    responsible-dev: principal,
    title: (string-ascii 256),
    description: (string-ascii 1024),
    severity: uint,
    status: uint,
    reported-at: uint,
    resolved-at: uint,
    downtime-minutes: uint,
    affected-users: uint,
    root-cause: (string-ascii 512),
    broadcast-sent: bool
  }
)

(define-map acknowledgments
  { rollback-id: uint, acknowledger: principal }
  { acknowledged-at: uint, comment: (string-ascii 256) }
)

(define-map developer-incidents
  principal
  {
    total-incidents: uint,
    critical-incidents: uint,
    total-downtime: uint,
    shame-score: uint,
    last-incident-at: uint
  }
)

(define-map lessons-learned
  uint
  {
    rollback-id: uint,
    lesson: (string-ascii 1024),
    prevention-steps: (string-ascii 1024),
    documented-by: principal,
    documented-at: uint,
    upvotes: uint
  }
)

(define-map severity-stats
  uint
  {
    count: uint,
    total-downtime: uint,
    avg-resolution-time: uint
  }
)

;; Private Functions
(define-private (is-valid-severity (severity uint))
  (and (>= severity SEVERITY-LOW) (<= severity SEVERITY-CATASTROPHIC))
)

(define-private (calculate-shame-score (severity uint) (downtime uint))
  (* severity (+ u1 (/ downtime u60)))
)

(define-private (update-developer-incidents (developer principal) (severity uint) (downtime uint))
  (let
    (
      (current-stats (default-to
        { total-incidents: u0, critical-incidents: u0, total-downtime: u0, shame-score: u0, last-incident-at: u0 }
        (map-get? developer-incidents developer)
      ))
      (is-critical (>= severity SEVERITY-HIGH))
      (shame-points (calculate-shame-score severity downtime))
    )
    (map-set developer-incidents developer {
      total-incidents: (+ (get total-incidents current-stats) u1),
      critical-incidents: (if is-critical (+ (get critical-incidents current-stats) u1) (get critical-incidents current-stats)),
      total-downtime: (+ (get total-downtime current-stats) downtime),
      shame-score: (+ (get shame-score current-stats) shame-points),
      last-incident-at: stacks-block-height
    })
  )
)

(define-private (update-severity-stats (severity uint) (downtime uint) (resolution-time uint))
  (let
    (
      (current-stats (default-to
        { count: u0, total-downtime: u0, avg-resolution-time: u0 }
        (map-get? severity-stats severity)
      ))
      (new-count (+ (get count current-stats) u1))
      (new-total-downtime (+ (get total-downtime current-stats) downtime))
      (new-avg-resolution (/ (+ (* (get avg-resolution-time current-stats) (get count current-stats)) resolution-time) new-count))
    )
    (map-set severity-stats severity {
      count: new-count,
      total-downtime: new-total-downtime,
      avg-resolution-time: new-avg-resolution
    })
  )
)

(define-private (broadcast-notification (rollback-id uint))
  ;; In a real implementation, this would trigger external notifications
  ;; For now, we just mark it as broadcast
  true
)

;; Public Functions
(define-public (record-rollback
  (responsible-dev principal)
  (title (string-ascii 256))
  (description (string-ascii 1024))
  (severity uint)
  (downtime-minutes uint)
  (affected-users uint)
  (root-cause (string-ascii 512))
)
  (let
    (
      (rollback-id (+ (var-get rollback-counter) u1))
    )
    (asserts! (is-valid-severity severity) ERR-INVALID-SEVERITY)
    
    (map-set rollbacks rollback-id {
      reporter: tx-sender,
      responsible-dev: responsible-dev,
      title: title,
      description: description,
      severity: severity,
      status: STATUS-REPORTED,
      reported-at: stacks-block-height,
      resolved-at: u0,
      downtime-minutes: downtime-minutes,
      affected-users: affected-users,
      root-cause: root-cause,
      broadcast-sent: (broadcast-notification rollback-id)
    })
    
    (var-set rollback-counter rollback-id)
    (var-set total-rollbacks (+ (var-get total-rollbacks) u1))
    (var-set total-downtime-minutes (+ (var-get total-downtime-minutes) downtime-minutes))
    
    (if (>= severity SEVERITY-HIGH)
      (var-set critical-incidents (+ (var-get critical-incidents) u1))
      true
    )
    
    (update-developer-incidents responsible-dev severity downtime-minutes)
    (ok rollback-id)
  )
)

(define-public (acknowledge-rollback (rollback-id uint) (comment (string-ascii 256)))
  (let
    (
      (rollback (unwrap! (map-get? rollbacks rollback-id) ERR-ROLLBACK-NOT-FOUND))
      (ack-key { rollback-id: rollback-id, acknowledger: tx-sender })
    )
    (asserts! (is-none (map-get? acknowledgments ack-key)) ERR-ALREADY-ACKNOWLEDGED)
    
    (map-set acknowledgments ack-key {
      acknowledged-at: stacks-block-height,
      comment: comment
    })
    
    (map-set rollbacks rollback-id
      (merge rollback { status: STATUS-ACKNOWLEDGED })
    )
    
    (ok true)
  )
)

(define-public (resolve-rollback (rollback-id uint))
  (let
    (
      (rollback (unwrap! (map-get? rollbacks rollback-id) ERR-ROLLBACK-NOT-FOUND))
      (resolution-time (- stacks-block-height (get reported-at rollback)))
    )
    (asserts! (or (is-eq tx-sender (get reporter rollback)) (is-eq tx-sender (get responsible-dev rollback))) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status rollback) STATUS-RESOLVED)) ERR-INVALID-STATUS)
    
    (map-set rollbacks rollback-id
      (merge rollback {
        status: STATUS-RESOLVED,
        resolved-at: stacks-block-height
      })
    )
    
    (update-severity-stats (get severity rollback) (get downtime-minutes rollback) resolution-time)
    (ok true)
  )
)

(define-public (document-lesson
  (rollback-id uint)
  (lesson (string-ascii 1024))
  (prevention-steps (string-ascii 1024))
)
  (let
    (
      (rollback (unwrap! (map-get? rollbacks rollback-id) ERR-ROLLBACK-NOT-FOUND))
      (lesson-id rollback-id)
    )
    (asserts! (is-eq (get status rollback) STATUS-RESOLVED) ERR-INVALID-STATUS)
    
    (map-set lessons-learned lesson-id {
      rollback-id: rollback-id,
      lesson: lesson,
      prevention-steps: prevention-steps,
      documented-by: tx-sender,
      documented-at: stacks-block-height,
      upvotes: u0
    })
    
    (map-set rollbacks rollback-id
      (merge rollback { status: STATUS-LESSON-LEARNED })
    )
    
    (ok lesson-id)
  )
)

(define-public (upvote-lesson (lesson-id uint))
  (let
    (
      (lesson (unwrap! (map-get? lessons-learned lesson-id) ERR-LESSON-NOT-FOUND))
    )
    (map-set lessons-learned lesson-id
      (merge lesson { upvotes: (+ (get upvotes lesson) u1) })
    )
    (ok true)
  )
)

(define-public (update-rollback-status (rollback-id uint) (new-status uint))
  (let
    (
      (rollback (unwrap! (map-get? rollbacks rollback-id) ERR-ROLLBACK-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get reporter rollback)) ERR-NOT-AUTHORIZED)
    
    (map-set rollbacks rollback-id
      (merge rollback { status: new-status })
    )
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-rollback (rollback-id uint))
  (ok (map-get? rollbacks rollback-id))
)

(define-read-only (get-developer-incidents (developer principal))
  (ok (map-get? developer-incidents developer))
)

(define-read-only (get-acknowledgment (rollback-id uint) (acknowledger principal))
  (ok (map-get? acknowledgments { rollback-id: rollback-id, acknowledger: acknowledger }))
)

(define-read-only (get-lesson (lesson-id uint))
  (ok (map-get? lessons-learned lesson-id))
)

(define-read-only (get-severity-stats (severity uint))
  (ok (map-get? severity-stats severity))
)

(define-read-only (get-total-stats)
  (ok {
    total-rollbacks: (var-get total-rollbacks),
    critical-incidents: (var-get critical-incidents),
    total-downtime-minutes: (var-get total-downtime-minutes),
    current-counter: (var-get rollback-counter)
  })
)

(define-read-only (calculate-developer-shame-rank (developer principal))
  (let
    (
      (stats (default-to
        { total-incidents: u0, critical-incidents: u0, total-downtime: u0, shame-score: u0, last-incident-at: u0 }
        (map-get? developer-incidents developer)
      ))
    )
    (ok (get shame-score stats))
  )
)

(define-read-only (get-incident-summary (rollback-id uint))
  (let
    (
      (rollback (unwrap! (map-get? rollbacks rollback-id) ERR-ROLLBACK-NOT-FOUND))
    )
    (ok {
      severity: (get severity rollback),
      downtime: (get downtime-minutes rollback),
      affected-users: (get affected-users rollback),
      status: (get status rollback),
      responsible: (get responsible-dev rollback)
    })
  )
)

;; title: rollback-humiliation-tracker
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

