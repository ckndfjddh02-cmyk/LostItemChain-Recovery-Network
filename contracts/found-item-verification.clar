;; found-item-verification
;; Verify found items match lost item descriptions and facilitate safe return to owners
;; This contract handles the verification process, matching found items with lost item records,
;; and manages the secure return process with escrow and dispute resolution.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-already-verified (err u203))
(define-constant err-invalid-match (err u204))
(define-constant err-escrow-active (err u205))
(define-constant err-insufficient-bond (err u206))
(define-constant err-verification-expired (err u207))
(define-constant err-dispute-active (err u208))
(define-constant min-bond-amount u1000000) ;; 1 STX minimum bond

;; Data Variables
(define-data-var next-found-id uint u1)
(define-data-var next-match-id uint u1)
(define-data-var total-found-items uint u0)
(define-data-var total-matches uint u0)
(define-data-var verification-period uint u1440) ;; 1440 blocks ~24 hours

;; Found Item Structure
(define-map found-items uint {
    finder: principal,
    description: (string-ascii 500),
    location: (string-ascii 200),
    finder-contact: (buff 32),
    verification-details: (string-ascii 300),
    photo-hash: (optional (buff 32)),
    timestamp: uint,
    status: (string-ascii 20),
    bond-amount: uint,
    category: (string-ascii 50)
})

;; Match Verification Structure
(define-map item-matches uint {
    found-item-id: uint,
    lost-item-id: uint,
    confidence-score: uint,  ;; 0-100
    verifier: principal,
    verification-timestamp: uint,
    status: (string-ascii 20),
    escrow-amount: uint,
    return-deadline: uint,
    dispute-window: uint
})

;; Escrow and Security
(define-map escrow-funds uint uint) ;; match-id -> amount
(define-map verification-bonds uint uint) ;; found-item-id -> bond amount
(define-map dispute-records uint {
    match-id: uint,
    disputer: principal,
    reason: (string-ascii 200),
    evidence-hash: (buff 32),
    resolution: (string-ascii 100),
    resolver: (optional principal),
    status: (string-ascii 20)
})

;; Indexing Maps
(define-map finder-items principal (list 50 uint))
(define-map location-found-items (string-ascii 200) (list 100 uint))
(define-map category-found-items (string-ascii 50) (list 200 uint))
(define-map active-matches principal (list 20 uint))
(define-map verifier-stats principal {
    total-verifications: uint,
    successful-matches: uint,
    disputed-matches: uint,
    reputation-score: uint
})

;; Helper Functions
(define-private (is-valid-bond (amount uint))
    (>= amount min-bond-amount)
)

(define-private (calculate-confidence-score (found-desc (string-ascii 500)) (lost-desc (string-ascii 500)))
    ;; Simplified matching algorithm - in reality this would be more sophisticated
    (if (is-eq found-desc lost-desc)
        u100
        u75  ;; Partial match assumed
    )
)

(define-private (update-finder-index (finder principal) (found-id uint))
    (let ((current-list (default-to (list) (map-get? finder-items finder))))
        (map-set finder-items finder (unwrap! (as-max-len? (append current-list found-id) u50) (err u999)))
        (ok true)
    )
)

(define-private (update-location-found-index (location (string-ascii 200)) (found-id uint))
    (let ((current-list (default-to (list) (map-get? location-found-items location))))
        (map-set location-found-items location (unwrap! (as-max-len? (append current-list found-id) u100) (err u999)))
        (ok true)
    )
)

(define-private (update-category-found-index (category (string-ascii 50)) (found-id uint))
    (let ((current-list (default-to (list) (map-get? category-found-items category))))
        (map-set category-found-items category (unwrap! (as-max-len? (append current-list found-id) u200) (err u999)))
        (ok true)
    )
)

(define-private (increment-verifier-stats (verifier principal))
    (let (
        (current-stats (default-to {total-verifications: u0, successful-matches: u0, disputed-matches: u0, reputation-score: u0}
                                   (map-get? verifier-stats verifier)))
    )
        (map-set verifier-stats verifier {
            total-verifications: (+ (get total-verifications current-stats) u1),
            successful-matches: (get successful-matches current-stats),
            disputed-matches: (get disputed-matches current-stats),
            reputation-score: (+ (get reputation-score current-stats) u5)
        })
        (ok true)
    )
)

;; Public Functions
(define-public (report-found-item
    (description (string-ascii 500))
    (location (string-ascii 200))
    (finder-contact (buff 32))
    (verification-details (string-ascii 300))
    (photo-hash (optional (buff 32)))
    (category (string-ascii 50))
    (bond-amount uint)
)
    (let (
        (found-id (var-get next-found-id))
        (current-block stacks-block-height)
    )
        (asserts! (is-valid-bond bond-amount) err-insufficient-bond)
        
        ;; Store found item
        (map-set found-items found-id {
            finder: tx-sender,
            description: description,
            location: location,
            finder-contact: finder-contact,
            verification-details: verification-details,
            photo-hash: photo-hash,
            timestamp: current-block,
            status: "pending",
            bond-amount: bond-amount,
            category: category
        })
        
        ;; Store bond
        (map-set verification-bonds found-id bond-amount)
        
        ;; Update indices
        (try! (update-finder-index tx-sender found-id))
        (try! (update-location-found-index location found-id))
        (try! (update-category-found-index category found-id))
        
        ;; Update counters
        (var-set next-found-id (+ found-id u1))
        (var-set total-found-items (+ (var-get total-found-items) u1))
        
        (ok found-id)
    )
)

(define-public (create-item-match
    (found-item-id uint)
    (lost-item-id uint)
    (confidence-score uint)
    (escrow-amount uint)
)
    (let (
        (match-id (var-get next-match-id))
        (current-block stacks-block-height)
        (found-item (unwrap! (map-get? found-items found-item-id) err-not-found))
    )
        (asserts! (<= confidence-score u100) err-invalid-match)
        (asserts! (>= confidence-score u50) err-invalid-match) ;; Minimum 50% confidence
        (asserts! (is-eq (get status found-item) "pending") (err u209))
        
        ;; Create match record
        (map-set item-matches match-id {
            found-item-id: found-item-id,
            lost-item-id: lost-item-id,
            confidence-score: confidence-score,
            verifier: tx-sender,
            verification-timestamp: current-block,
            status: "pending-verification",
            escrow-amount: escrow-amount,
            return-deadline: (+ current-block u4320), ;; 3 days
            dispute-window: (+ current-block u8640)   ;; 6 days
        })
        
        ;; Update found item status
        (map-set found-items found-item-id (merge found-item {status: "matched"}))
        
        ;; Store escrow
        (map-set escrow-funds match-id escrow-amount)
        
        ;; Update stats
        (unwrap-panic (increment-verifier-stats tx-sender))
        
        ;; Update counters
        (var-set next-match-id (+ match-id u1))
        (var-set total-matches (+ (var-get total-matches) u1))
        
        (ok match-id)
    )
)

(define-public (confirm-item-return (match-id uint) (owner principal))
    (let (
        (match-data (unwrap! (map-get? item-matches match-id) err-not-found))
        (found-item (unwrap! (map-get? found-items (get found-item-id match-data)) err-not-found))
    )
        (asserts! (is-eq tx-sender owner) err-unauthorized)
        (asserts! (is-eq (get status match-data) "pending-verification") (err u210))
        (asserts! (< stacks-block-height (get return-deadline match-data)) err-verification-expired)
        
        ;; Update match status
        (map-set item-matches match-id (merge match-data {status: "completed"}))
        
        ;; Update found item status
        (map-set found-items (get found-item-id match-data) 
                 (merge found-item {status: "returned"}))
        
        ;; Update verifier stats - successful match
        (let (
            (verifier-stats-current (default-to {total-verifications: u0, successful-matches: u0, disputed-matches: u0, reputation-score: u0}
                                               (map-get? verifier-stats (get verifier match-data))))
        )
            (map-set verifier-stats (get verifier match-data) {
                total-verifications: (get total-verifications verifier-stats-current),
                successful-matches: (+ (get successful-matches verifier-stats-current) u1),
                disputed-matches: (get disputed-matches verifier-stats-current),
                reputation-score: (+ (get reputation-score verifier-stats-current) u20)
            })
        )
        
        (ok true)
    )
)

(define-public (dispute-match
    (match-id uint)
    (reason (string-ascii 200))
    (evidence-hash (buff 32))
)
    (let (
        (match-data (unwrap! (map-get? item-matches match-id) err-not-found))
    )
        (asserts! (< stacks-block-height (get dispute-window match-data)) (err u211))
        (asserts! (not (is-eq (get status match-data) "completed")) (err u212))
        
        ;; Create dispute record
        (map-set dispute-records match-id {
            match-id: match-id,
            disputer: tx-sender,
            reason: reason,
            evidence-hash: evidence-hash,
            resolution: "",
            resolver: none,
            status: "open"
        })
        
        ;; Update match status
        (map-set item-matches match-id (merge match-data {status: "disputed"}))
        
        (ok true)
    )
)

(define-public (resolve-dispute
    (match-id uint)
    (resolution (string-ascii 100))
    (favor-finder bool)
)
    (let (
        (dispute (unwrap! (map-get? dispute-records match-id) err-not-found))
        (match-data (unwrap! (map-get? item-matches match-id) err-not-found))
    )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-eq (get status dispute) "open") (err u213))
        
        ;; Update dispute record
        (map-set dispute-records match-id (merge dispute {
            resolution: resolution,
            resolver: (some tx-sender),
            status: "resolved"
        }))
        
        ;; Update match status based on resolution
        (if favor-finder
            (map-set item-matches match-id (merge match-data {status: "completed"}))
            (map-set item-matches match-id (merge match-data {status: "invalid"}))
        )
        
        ;; Update verifier stats - disputed match
        (let (
            (verifier-stats-current (default-to {total-verifications: u0, successful-matches: u0, disputed-matches: u0, reputation-score: u0}
                                               (map-get? verifier-stats (get verifier match-data))))
        )
            (map-set verifier-stats (get verifier match-data) {
                total-verifications: (get total-verifications verifier-stats-current),
                successful-matches: (get successful-matches verifier-stats-current),
                disputed-matches: (+ (get disputed-matches verifier-stats-current) u1),
                reputation-score: (if favor-finder 
                                   (+ (get reputation-score verifier-stats-current) u10)
                                   (- (get reputation-score verifier-stats-current) u10))
            })
        )
        
        (ok true)
    )
)

;; Read-only Functions
(define-read-only (get-found-item (found-id uint))
    (map-get? found-items found-id)
)

(define-read-only (get-item-match (match-id uint))
    (map-get? item-matches match-id)
)

(define-read-only (get-finder-items (finder principal))
    (default-to (list) (map-get? finder-items finder))
)

(define-read-only (get-location-found-items (location (string-ascii 200)))
    (default-to (list) (map-get? location-found-items location))
)

(define-read-only (get-category-found-items (category (string-ascii 50)))
    (default-to (list) (map-get? category-found-items category))
)

(define-read-only (get-verifier-stats (verifier principal))
    (default-to {total-verifications: u0, successful-matches: u0, disputed-matches: u0, reputation-score: u0}
               (map-get? verifier-stats verifier))
)

(define-read-only (get-dispute-record (match-id uint))
    (map-get? dispute-records match-id)
)

(define-read-only (get-escrow-amount (match-id uint))
    (default-to u0 (map-get? escrow-funds match-id))
)

(define-read-only (get-verification-bond (found-id uint))
    (default-to u0 (map-get? verification-bonds found-id))
)

(define-read-only (get-contract-stats)
    {
        total-found-items: (var-get total-found-items),
        total-matches: (var-get total-matches),
        next-found-id: (var-get next-found-id),
        next-match-id: (var-get next-match-id),
        verification-period: (var-get verification-period)
    }
)

