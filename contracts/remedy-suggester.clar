;; Remedy Suggester
;; Proposes patches for either side (code or documentation)
;; Manages remedy proposals, voting, and implementation tracking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-remedy-type (err u203))
(define-constant err-already-implemented (err u204))
(define-constant err-insufficient-votes (err u205))
(define-constant err-invalid-drift (err u206))
(define-constant err-already-voted (err u207))

;; Data Variables
(define-data-var remedy-counter uint u0)
(define-data-var vote-threshold uint u3)
(define-data-var total-implemented-remedies uint u0)

;; Data Maps

;; Stores remedy proposals
(define-map remedies
  { remedy-id: uint }
  {
    drift-id: (string-ascii 64),
    remedy-type: (string-ascii 16),
    patch: (string-utf8 512),
    rationale: (string-utf8 256),
    proposed-at: uint,
    proposed-by: principal,
    votes: uint,
    implemented: bool,
    implemented-at: uint
  }
)

;; Maps drift-id to remedy IDs
(define-map drift-remedy-index
  { drift-id: (string-ascii 64) }
  { remedy-ids: (list 20 uint) }
)

;; Tracks votes on remedies
(define-map remedy-votes
  { remedy-id: uint, voter: principal }
  { voted: bool, timestamp: uint }
)

;; Tracks remedy statistics by type
(define-map remedy-type-stats
  { remedy-type: (string-ascii 16) }
  { proposed: uint, implemented: uint }
)

;; Stores alternative patches for comparison
(define-map alternative-patches
  { remedy-id: uint, alt-id: uint }
  {
    patch: (string-utf8 512),
    suggested-by: principal,
    votes: uint
  }
)

;; Public Functions

;; Propose a code fix to match documentation
(define-public (propose-code-fix (drift-id (string-ascii 64))
                                  (patch (string-utf8 512))
                                  (rationale (string-utf8 256)))
  (let
    (
      (remedy-id (var-get remedy-counter))
      (current-remedies (default-to { remedy-ids: (list) }
                        (map-get? drift-remedy-index { drift-id: drift-id })))
    )
    (asserts! (> (len drift-id) u0) err-invalid-drift)
    
    ;; Store remedy proposal
    (map-set remedies
      { remedy-id: remedy-id }
      {
        drift-id: drift-id,
        remedy-type: "code-fix",
        patch: patch,
        rationale: rationale,
        proposed-at: stacks-block-height,
        proposed-by: tx-sender,
        votes: u0,
        implemented: false,
        implemented-at: u0
      }
    )
    
    ;; Update drift-remedy index
    (map-set drift-remedy-index
      { drift-id: drift-id }
      { remedy-ids: (unwrap-panic (as-max-len?
                     (append (get remedy-ids current-remedies) remedy-id) u20)) }
    )
    
    ;; Update remedy type statistics
    (update-remedy-stats "code-fix" true)
    
    ;; Increment counter
    (var-set remedy-counter (+ remedy-id u1))
    (ok remedy-id)
  )
)

;; Propose documentation update to match code
(define-public (propose-doc-update (drift-id (string-ascii 64))
                                    (patch (string-utf8 512))
                                    (rationale (string-utf8 256)))
  (let
    (
      (remedy-id (var-get remedy-counter))
      (current-remedies (default-to { remedy-ids: (list) }
                        (map-get? drift-remedy-index { drift-id: drift-id })))
    )
    (asserts! (> (len drift-id) u0) err-invalid-drift)
    
    ;; Store remedy proposal
    (map-set remedies
      { remedy-id: remedy-id }
      {
        drift-id: drift-id,
        remedy-type: "doc-update",
        patch: patch,
        rationale: rationale,
        proposed-at: stacks-block-height,
        proposed-by: tx-sender,
        votes: u0,
        implemented: false,
        implemented-at: u0
      }
    )
    
    ;; Update drift-remedy index
    (map-set drift-remedy-index
      { drift-id: drift-id }
      { remedy-ids: (unwrap-panic (as-max-len?
                     (append (get remedy-ids current-remedies) remedy-id) u20)) }
    )
    
    ;; Update remedy type statistics
    (update-remedy-stats "doc-update" true)
    
    ;; Increment counter
    (var-set remedy-counter (+ remedy-id u1))
    (ok remedy-id)
  )
)

;; Vote on a remedy proposal
(define-public (vote-remedy (remedy-id uint))
  (let
    (
      (remedy (unwrap! (map-get? remedies { remedy-id: remedy-id }) err-not-found))
      (has-voted (default-to { voted: false, timestamp: u0 }
                  (map-get? remedy-votes { remedy-id: remedy-id, voter: tx-sender })))
    )
    (asserts! (not (get voted has-voted)) err-already-voted)
    (asserts! (not (get implemented remedy)) err-already-implemented)
    
    ;; Record vote
    (map-set remedy-votes
      { remedy-id: remedy-id, voter: tx-sender }
      { voted: true, timestamp: stacks-block-height }
    )
    
    ;; Increment vote count
    (map-set remedies
      { remedy-id: remedy-id }
      (merge remedy { votes: (+ (get votes remedy) u1) })
    )
    
    (ok true)
  )
)

;; Apply/implement a remedy
(define-public (apply-remedy (remedy-id uint))
  (let
    (
      (remedy (unwrap! (map-get? remedies { remedy-id: remedy-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (get implemented remedy)) err-already-implemented)
    (asserts! (>= (get votes remedy) (var-get vote-threshold)) err-insufficient-votes)
    
    ;; Mark remedy as implemented
    (map-set remedies
      { remedy-id: remedy-id }
      (merge remedy { implemented: true, implemented-at: stacks-block-height })
    )
    
    ;; Update statistics
    (update-remedy-stats (get remedy-type remedy) false)
    (var-set total-implemented-remedies (+ (var-get total-implemented-remedies) u1))
    
    (ok true)
  )
)

;; Add alternative patch for a remedy
(define-public (add-alternative (remedy-id uint)
                                (alt-id uint)
                                (patch (string-utf8 512)))
  (begin
    (asserts! (is-some (map-get? remedies { remedy-id: remedy-id })) err-not-found)
    
    (map-set alternative-patches
      { remedy-id: remedy-id, alt-id: alt-id }
      {
        patch: patch,
        suggested-by: tx-sender,
        votes: u0
      }
    )
    (ok true)
  )
)

;; Update vote threshold
(define-public (set-vote-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set vote-threshold new-threshold)
    (ok true)
  )
)

;; Read-only Functions

;; Get remedy details
(define-read-only (get-remedy (remedy-id uint))
  (ok (map-get? remedies { remedy-id: remedy-id }))
)

;; Get all remedy IDs for a drift
(define-read-only (get-drift-remedies (drift-id (string-ascii 64)))
  (ok (default-to { remedy-ids: (list) }
       (map-get? drift-remedy-index { drift-id: drift-id })))
)

;; Check if user has voted on a remedy
(define-read-only (has-voted (remedy-id uint) (voter principal))
  (ok (default-to { voted: false, timestamp: u0 }
       (map-get? remedy-votes { remedy-id: remedy-id, voter: voter })))
)

;; Get alternative patch
(define-read-only (get-alternative (remedy-id uint) (alt-id uint))
  (ok (map-get? alternative-patches { remedy-id: remedy-id, alt-id: alt-id }))
)

;; Get remedy type statistics
(define-read-only (get-remedy-type-stats (remedy-type (string-ascii 16)))
  (ok (default-to { proposed: u0, implemented: u0 }
       (map-get? remedy-type-stats { remedy-type: remedy-type })))
)

;; Get total remedy count
(define-read-only (get-remedy-count)
  (ok (var-get remedy-counter))
)

;; Get vote threshold
(define-read-only (get-vote-threshold)
  (ok (var-get vote-threshold))
)

;; Get total implemented remedies
(define-read-only (get-implemented-count)
  (ok (var-get total-implemented-remedies))
)

;; Get contract owner
(define-read-only (get-owner)
  (ok contract-owner)
)

;; Calculate remedy effectiveness score (votes/time ratio)
(define-read-only (get-remedy-score (remedy-id uint))
  (match (map-get? remedies { remedy-id: remedy-id })
    remedy
      (let
        (
          (age (- stacks-block-height (get proposed-at remedy)))
          (score (if (> age u0)
                    (/ (* (get votes remedy) u100) age)
                    u0))
        )
        (ok score)
      )
    err-not-found
  )
)

;; Private Functions

;; Update remedy type statistics
(define-private (update-remedy-stats (remedy-type (string-ascii 16)) (is-proposal bool))
  (let
    (
      (current-stats (default-to { proposed: u0, implemented: u0 }
                      (map-get? remedy-type-stats { remedy-type: remedy-type })))
    )
    (if is-proposal
      (map-set remedy-type-stats
        { remedy-type: remedy-type }
        (merge current-stats { proposed: (+ (get proposed current-stats) u1) }))
      (map-set remedy-type-stats
        { remedy-type: remedy-type }
        (merge current-stats { implemented: (+ (get implemented current-stats) u1) }))
    )
  )
)

;; title: remedy-suggester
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

