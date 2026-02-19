;; Overengineering Justification Generator Smart Contract
;; Manages refactoring proposals, voting, and complexity tracking

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-VOTED (err u102))
(define-constant ERR-INVALID-COMPLEXITY (err u103))
(define-constant ERR-PROPOSAL-CLOSED (err u104))
(define-constant ERR-INVALID-STATUS (err u105))
(define-constant ERR-INSUFFICIENT-VOTES (err u106))

;; Status constants
(define-constant STATUS-PENDING u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-IMPLEMENTED u4)

;; Complexity thresholds
(define-constant MIN-COMPLEXITY u1)
(define-constant MAX-COMPLEXITY u100)
(define-constant APPROVAL-THRESHOLD u3)

;; Data Variables
(define-data-var proposal-counter uint u0)
(define-data-var total-proposals-submitted uint u0)
(define-data-var total-approved-proposals uint u0)
(define-data-var total-rejected-proposals uint u0)

;; Data Maps
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 256),
    description: (string-ascii 1024),
    complexity-score: uint,
    status: uint,
    created-at: uint,
    votes-for: uint,
    votes-against: uint,
    pattern-type: (string-ascii 64),
    justification: (string-ascii 512)
  }
)

(define-map proposal-voters
  { proposal-id: uint, voter: principal }
  { vote: bool, weight: uint, voted-at: uint }
)

(define-map developer-stats
  principal
  {
    proposals-created: uint,
    proposals-approved: uint,
    total-votes-cast: uint,
    reputation-score: uint
  }
)

(define-map complexity-patterns
  (string-ascii 64)
  {
    usage-count: uint,
    average-complexity: uint,
    success-rate: uint
  }
)

;; Private Functions
(define-private (is-valid-complexity (score uint))
  (and (>= score MIN-COMPLEXITY) (<= score MAX-COMPLEXITY))
)

(define-private (calculate-vote-weight (voter principal))
  (let
    (
      (stats (default-to
        { proposals-created: u0, proposals-approved: u0, total-votes-cast: u0, reputation-score: u0 }
        (map-get? developer-stats voter)
      ))
    )
    (+ u1 (/ (get reputation-score stats) u10))
  )
)

(define-private (update-developer-stats (developer principal) (approved bool))
  (let
    (
      (current-stats (default-to
        { proposals-created: u0, proposals-approved: u0, total-votes-cast: u0, reputation-score: u0 }
        (map-get? developer-stats developer)
      ))
    )
    (map-set developer-stats developer
      (merge current-stats {
        proposals-created: (+ (get proposals-created current-stats) u1),
        proposals-approved: (if approved (+ (get proposals-approved current-stats) u1) (get proposals-approved current-stats)),
        reputation-score: (if approved (+ (get reputation-score current-stats) u5) (get reputation-score current-stats))
      })
    )
  )
)

(define-private (update-pattern-stats (pattern (string-ascii 64)) (complexity uint) (approved bool))
  (let
    (
      (current-pattern (default-to
        { usage-count: u0, average-complexity: u0, success-rate: u0 }
        (map-get? complexity-patterns pattern)
      ))
      (new-usage-count (+ (get usage-count current-pattern) u1))
      (new-avg-complexity (/ (+ (* (get average-complexity current-pattern) (get usage-count current-pattern)) complexity) new-usage-count))
      (new-success-rate (if approved
        (/ (* (+ (* (get success-rate current-pattern) (get usage-count current-pattern)) u100) u1) new-usage-count)
        (/ (* (get success-rate current-pattern) (get usage-count current-pattern)) new-usage-count)
      ))
    )
    (map-set complexity-patterns pattern {
      usage-count: new-usage-count,
      average-complexity: new-avg-complexity,
      success-rate: new-success-rate
    })
  )
)

;; Public Functions
(define-public (create-proposal
  (title (string-ascii 256))
  (description (string-ascii 1024))
  (complexity uint)
  (pattern-type (string-ascii 64))
  (justification (string-ascii 512))
)
  (let
    (
      (proposal-id (+ (var-get proposal-counter) u1))
    )
    (asserts! (is-valid-complexity complexity) ERR-INVALID-COMPLEXITY)
    (map-set proposals proposal-id {
      proposer: tx-sender,
      title: title,
      description: description,
      complexity-score: complexity,
      status: STATUS-PENDING,
      created-at: stacks-block-height,
      votes-for: u0,
      votes-against: u0,
      pattern-type: pattern-type,
      justification: justification
    })
    (var-set proposal-counter proposal-id)
    (var-set total-proposals-submitted (+ (var-get total-proposals-submitted) u1))
    (update-developer-stats tx-sender false)
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
      (vote-weight (calculate-vote-weight tx-sender))
      (voter-key { proposal-id: proposal-id, voter: tx-sender })
    )
    (asserts! (is-eq (get status proposal) STATUS-PENDING) ERR-PROPOSAL-CLOSED)
    (asserts! (is-none (map-get? proposal-voters voter-key)) ERR-ALREADY-VOTED)
    
    (map-set proposal-voters voter-key {
      vote: vote-for,
      weight: vote-weight,
      voted-at: stacks-block-height
    })
    
    (map-set proposals proposal-id
      (merge proposal {
        votes-for: (if vote-for (+ (get votes-for proposal) vote-weight) (get votes-for proposal)),
        votes-against: (if vote-for (get votes-against proposal) (+ (get votes-against proposal) vote-weight))
      })
    )
    
    ;; Update voter stats
    (let
      (
        (voter-stats (default-to
          { proposals-created: u0, proposals-approved: u0, total-votes-cast: u0, reputation-score: u0 }
          (map-get? developer-stats tx-sender)
        ))
      )
      (map-set developer-stats tx-sender
        (merge voter-stats {
          total-votes-cast: (+ (get total-votes-cast voter-stats) u1),
          reputation-score: (+ (get reputation-score voter-stats) u1)
        })
      )
    )
    
    (ok true)
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
      (votes-for (get votes-for proposal))
      (votes-against (get votes-against proposal))
      (total-votes (+ votes-for votes-against))
    )
    (asserts! (is-eq (get status proposal) STATUS-PENDING) ERR-PROPOSAL-CLOSED)
    (asserts! (>= total-votes APPROVAL-THRESHOLD) ERR-INSUFFICIENT-VOTES)
    
    (let
      (
        (approved (> votes-for votes-against))
        (new-status (if approved STATUS-APPROVED STATUS-REJECTED))
      )
      (map-set proposals proposal-id
        (merge proposal { status: new-status })
      )
      
      (if approved
        (var-set total-approved-proposals (+ (var-get total-approved-proposals) u1))
        (var-set total-rejected-proposals (+ (var-get total-rejected-proposals) u1))
      )
      
      (update-developer-stats (get proposer proposal) approved)
      (update-pattern-stats (get pattern-type proposal) (get complexity-score proposal) approved)
      
      (ok approved)
    )
  )
)

(define-public (mark-as-implemented (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) ERR-PROPOSAL-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get proposer proposal)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status proposal) STATUS-APPROVED) ERR-INVALID-STATUS)
    
    (map-set proposals proposal-id
      (merge proposal { status: STATUS-IMPLEMENTED })
    )
    (ok true)
  )
)

;; Read-Only Functions
(define-read-only (get-proposal (proposal-id uint))
  (ok (map-get? proposals proposal-id))
)

(define-read-only (get-developer-stats (developer principal))
  (ok (map-get? developer-stats developer))
)

(define-read-only (get-pattern-stats (pattern (string-ascii 64)))
  (ok (map-get? complexity-patterns pattern))
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (ok (map-get? proposal-voters { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (get-total-stats)
  (ok {
    total-proposals: (var-get total-proposals-submitted),
    total-approved: (var-get total-approved-proposals),
    total-rejected: (var-get total-rejected-proposals),
    current-counter: (var-get proposal-counter)
  })
)

(define-read-only (calculate-complexity-recommendation (pattern (string-ascii 64)))
  (let
    (
      (pattern-stats (default-to
        { usage-count: u0, average-complexity: u50, success-rate: u50 }
        (map-get? complexity-patterns pattern)
      ))
    )
    (ok (get average-complexity pattern-stats))
  )
)

;; title: overengineering-justification-generator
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

