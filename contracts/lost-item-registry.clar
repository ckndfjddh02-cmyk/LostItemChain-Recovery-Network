;; lost-item-registry
;; Register lost items with descriptions, photos, and last known locations for community search
;; This contract manages the core registry of lost items and allows owners to register lost items
;; with detailed information including descriptions, categories, locations, and reward amounts.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-reward (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-item-found (err u105))
(define-constant err-expired (err u106))

;; Data Variables
(define-data-var next-item-id uint u1)
(define-data-var total-items uint u0)
(define-data-var total-rewards uint u0)

;; Maps
(define-map lost-items uint {
    owner: principal,
    description: (string-ascii 500),
    category: (string-ascii 50),
    last-location: (string-ascii 200),
    reward-amount: uint,
    contact-hash: (buff 32),
    timestamp: uint,
    status: (string-ascii 20),
    expiry-block: uint,
    photo-hash: (optional (buff 32)),
    tags: (list 10 (string-ascii 30))
})

(define-map owner-items principal (list 100 uint))
(define-map category-items (string-ascii 50) (list 1000 uint))
(define-map location-items (string-ascii 200) (list 500 uint))
(define-map item-claims uint principal)
(define-map user-stats principal {
    items-lost: uint,
    items-recovered: uint,
    total-rewards-offered: uint,
    reputation-score: uint
})

;; Helper Functions
(define-private (is-valid-reward (amount uint))
    (and (> amount u0) (<= amount u10000000000))  ;; Max 10,000 STX equivalent
)

(define-private (is-item-owner (item-id uint) (user principal))
    (match (map-get? lost-items item-id)
        item-data (is-eq (get owner item-data) user)
        false
    )
)

(define-private (update-category-index (category (string-ascii 50)) (item-id uint))
    (let ((current-list (default-to (list) (map-get? category-items category))))
        (map-set category-items category (unwrap! (as-max-len? (append current-list item-id) u1000) (err u999)))
        (ok true)
    )
)

(define-private (update-location-index (location (string-ascii 200)) (item-id uint))
    (let ((current-list (default-to (list) (map-get? location-items location))))
        (map-set location-items location (unwrap! (as-max-len? (append current-list item-id) u500) (err u999)))
        (ok true)
    )
)

(define-private (update-owner-index (owner principal) (item-id uint))
    (let ((current-list (default-to (list) (map-get? owner-items owner))))
        (map-set owner-items owner (unwrap! (as-max-len? (append current-list item-id) u100) (err u999)))
        (ok true)
    )
)

(define-private (increment-user-stats (user principal) (reward-amount uint))
    (let (
        (current-stats (default-to {items-lost: u0, items-recovered: u0, total-rewards-offered: u0, reputation-score: u0} 
                                   (map-get? user-stats user)))
    )
        (map-set user-stats user {
            items-lost: (+ (get items-lost current-stats) u1),
            items-recovered: (get items-recovered current-stats),
            total-rewards-offered: (+ (get total-rewards-offered current-stats) reward-amount),
            reputation-score: (+ (get reputation-score current-stats) u10)
        })
        (ok true)
    )
)

;; Public Functions
(define-public (register-lost-item 
    (description (string-ascii 500))
    (category (string-ascii 50))
    (last-location (string-ascii 200))
    (reward-amount uint)
    (contact-hash (buff 32))
    (expiry-blocks uint)
    (photo-hash (optional (buff 32)))
    (tags (list 10 (string-ascii 30)))
)
    (let (
        (item-id (var-get next-item-id))
        (current-block stacks-block-height)
    )
        (asserts! (is-valid-reward reward-amount) err-invalid-reward)
        (asserts! (> expiry-blocks u0) (err u107))
        (asserts! (<= expiry-blocks u52560) (err u108))  ;; Max 1 year
        
        ;; Store item data
        (map-set lost-items item-id {
            owner: tx-sender,
            description: description,
            category: category,
            last-location: last-location,
            reward-amount: reward-amount,
            contact-hash: contact-hash,
            timestamp: current-block,
            status: "active",
            expiry-block: (+ current-block expiry-blocks),
            photo-hash: photo-hash,
            tags: tags
        })
        
        ;; Update indices
        (try! (update-owner-index tx-sender item-id))
        (try! (update-category-index category item-id))
        (try! (update-location-index last-location item-id))
        (unwrap-panic (increment-user-stats tx-sender reward-amount))
        
        ;; Update counters
        (var-set next-item-id (+ item-id u1))
        (var-set total-items (+ (var-get total-items) u1))
        (var-set total-rewards (+ (var-get total-rewards) reward-amount))
        
        (ok item-id)
    )
)

(define-public (update-item-status (item-id uint) (new-status (string-ascii 20)))
    (let ((item-data (unwrap! (map-get? lost-items item-id) err-not-found)))
        (asserts! (is-item-owner item-id tx-sender) err-unauthorized)
        (asserts! (not (is-eq (get status item-data) "found")) err-item-found)
        
        (map-set lost-items item-id (merge item-data {status: new-status}))
        (ok true)
    )
)

(define-public (mark-item-found (item-id uint) (finder principal))
    (let ((item-data (unwrap! (map-get? lost-items item-id) err-not-found)))
        (asserts! (is-item-owner item-id tx-sender) err-unauthorized)
        (asserts! (is-eq (get status item-data) "active") (err u109))
        (asserts! (< stacks-block-height (get expiry-block item-data)) err-expired)
        
        (map-set lost-items item-id (merge item-data {status: "found"}))
        (map-set item-claims item-id finder)
        
        ;; Update finder stats
        (let (
            (finder-stats (default-to {items-lost: u0, items-recovered: u0, total-rewards-offered: u0, reputation-score: u0} 
                                      (map-get? user-stats finder)))
        )
            (map-set user-stats finder {
                items-lost: (get items-lost finder-stats),
                items-recovered: (+ (get items-recovered finder-stats) u1),
                total-rewards-offered: (get total-rewards-offered finder-stats),
                reputation-score: (+ (get reputation-score finder-stats) u50)
            })
        )
        
        (ok true)
    )
)

(define-public (extend-expiry (item-id uint) (additional-blocks uint))
    (let ((item-data (unwrap! (map-get? lost-items item-id) err-not-found)))
        (asserts! (is-item-owner item-id tx-sender) err-unauthorized)
        (asserts! (is-eq (get status item-data) "active") (err u110))
        (asserts! (<= additional-blocks u26280) (err u111))  ;; Max 6 months extension
        
        (map-set lost-items item-id 
            (merge item-data {expiry-block: (+ (get expiry-block item-data) additional-blocks)})
        )
        (ok true)
    )
)

;; Read-only functions
(define-read-only (get-item (item-id uint))
    (map-get? lost-items item-id)
)

(define-read-only (get-user-items (user principal))
    (default-to (list) (map-get? owner-items user))
)

(define-read-only (get-category-items (category (string-ascii 50)))
    (default-to (list) (map-get? category-items category))
)

(define-read-only (get-location-items (location (string-ascii 200)))
    (default-to (list) (map-get? location-items location))
)

(define-read-only (get-user-stats (user principal))
    (default-to {items-lost: u0, items-recovered: u0, total-rewards-offered: u0, reputation-score: u0} 
                (map-get? user-stats user))
)

(define-read-only (get-item-finder (item-id uint))
    (map-get? item-claims item-id)
)

(define-read-only (get-contract-stats)
    {
        total-items: (var-get total-items),
        total-rewards: (var-get total-rewards),
        next-item-id: (var-get next-item-id)
    }
)

(define-read-only (is-item-expired (item-id uint))
    (match (map-get? lost-items item-id)
        item-data (>= stacks-block-height (get expiry-block item-data))
        true
    )
)

(define-read-only (get-active-items-count)
    ;; This is a simplified count - in a real implementation, you'd maintain this counter
    (var-get total-items)
)

