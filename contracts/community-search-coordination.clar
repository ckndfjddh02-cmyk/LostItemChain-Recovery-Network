;; community-search-coordination
;; Coordinate community members to help search for lost items in local areas
;; This contract manages volunteer search efforts, area assignments, search progress tracking,
;; and coordination between multiple volunteers working on the same lost item cases.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-unauthorized (err u302))
(define-constant err-already-assigned (err u303))
(define-constant err-search-complete (err u304))
(define-constant err-invalid-zone (err u305))
(define-constant err-insufficient-reputation (err u306))
(define-constant min-reputation-score u50)

;; Data Variables
(define-data-var next-search-id uint u1)
(define-data-var next-zone-id uint u1)
(define-data-var total-searches uint u0)
(define-data-var total-volunteers uint u0)
(define-data-var active-searches uint u0)

;; Search Campaign Structure
(define-map search-campaigns uint {
    lost-item-id: uint,
    coordinator: principal,
    search-area: (string-ascii 300),
    urgency-level: uint,  ;; 1-5 scale
    max-volunteers: uint,
    current-volunteers: uint,
    reward-pool: uint,
    start-timestamp: uint,
    end-timestamp: uint,
    status: (string-ascii 20),
    search-zones: (list 20 uint),
    total-coverage: uint  ;; Percentage of area covered
})

;; Search Zone Structure
(define-map search-zones uint {
    search-id: uint,
    zone-description: (string-ascii 200),
    assigned-volunteer: (optional principal),
    coverage-status: (string-ascii 20),
    last-searched: uint,
    search-notes: (string-ascii 300),
    priority-level: uint,
    estimated-time: uint
})

;; Volunteer Profiles
(define-map volunteer-profiles principal {
    registration-timestamp: uint,
    location-preferences: (list 10 (string-ascii 100)),
    availability-hours: uint,  ;; Hours per week
    specializations: (list 5 (string-ascii 50)),
    search-history: (list 50 uint),
    reputation-score: uint,
    total-searches: uint,
    successful-finds: uint,
    current-assignments: (list 10 uint)
})

;; Search Assignment Tracking
(define-map search-assignments uint {
    volunteer: principal,
    search-id: uint,
    zone-id: uint,
    assignment-timestamp: uint,
    expected-completion: uint,
    status: (string-ascii 20),
    progress-updates: (list 10 (string-ascii 100)),
    time-spent: uint
})

;; Progress Tracking
(define-map search-progress uint {
    search-id: uint,
    zones-assigned: uint,
    zones-completed: uint,
    zones-in-progress: uint,
    total-volunteer-hours: uint,
    last-update: uint,
    completion-percentage: uint
})

;; Indexing Maps
(define-map volunteer-searches principal (list 50 uint))
(define-map area-searches (string-ascii 300) (list 100 uint))
(define-map urgent-searches uint (list 20 uint)) ;; urgency-level -> search-ids
(define-map coordinator-searches principal (list 30 uint))
(define-map active-assignments principal (list 10 uint))

;; Helper Functions
(define-private (is-registered-volunteer (volunteer principal))
    (is-some (map-get? volunteer-profiles volunteer))
)

(define-private (has-sufficient-reputation (volunteer principal))
    (match (map-get? volunteer-profiles volunteer)
        profile (>= (get reputation-score profile) min-reputation-score)
        false
    )
)

(define-private (calculate-search-urgency (lost-item-id uint))
    ;; Simplified urgency calculation - would integrate with lost-item-registry
    u3  ;; Default medium urgency
)

(define-private (update-volunteer-search-index (volunteer principal) (search-id uint))
    (let ((current-list (default-to (list) (map-get? volunteer-searches volunteer))))
        (map-set volunteer-searches volunteer (unwrap! (as-max-len? (append current-list search-id) u50) (err u999)))
        (ok true)
    )
)

(define-private (update-area-search-index (area (string-ascii 300)) (search-id uint))
    (let ((current-list (default-to (list) (map-get? area-searches area))))
        (map-set area-searches area (unwrap! (as-max-len? (append current-list search-id) u100) (err u999)))
        (ok true)
    )
)

(define-private (update-coordinator-index (coordinator principal) (search-id uint))
    (let ((current-list (default-to (list) (map-get? coordinator-searches coordinator))))
        (map-set coordinator-searches coordinator (unwrap! (as-max-len? (append current-list search-id) u30) (err u999)))
        (ok true)
    )
)

(define-private (increment-volunteer-stats (volunteer principal))
    (match (map-get? volunteer-profiles volunteer)
        profile (begin
            (map-set volunteer-profiles volunteer (merge profile {
                total-searches: (+ (get total-searches profile) u1),
                reputation-score: (+ (get reputation-score profile) u5)
            }))
            (ok true)
        )
        (err u999)
    )
)

;; Public Functions
(define-public (register-volunteer 
    (location-preferences (list 10 (string-ascii 100)))
    (availability-hours uint)
    (specializations (list 5 (string-ascii 50)))
)
    (let ((current-block stacks-block-height))
        (asserts! (is-none (map-get? volunteer-profiles tx-sender)) err-already-assigned)
        
        (map-set volunteer-profiles tx-sender {
            registration-timestamp: current-block,
            location-preferences: location-preferences,
            availability-hours: availability-hours,
            specializations: specializations,
            search-history: (list),
            reputation-score: u100,  ;; Starting reputation
            total-searches: u0,
            successful-finds: u0,
            current-assignments: (list)
        })
        
        (var-set total-volunteers (+ (var-get total-volunteers) u1))
        (ok true)
    )
)

(define-public (create-search-campaign
    (lost-item-id uint)
    (search-area (string-ascii 300))
    (max-volunteers uint)
    (reward-pool uint)
    (duration-blocks uint)
    (zone-descriptions (list 20 (string-ascii 200)))
)
    (let (
        (search-id (var-get next-search-id))
        (current-block stacks-block-height)
        (urgency (calculate-search-urgency lost-item-id))
    )
        (asserts! (> max-volunteers u0) (err u307))
        (asserts! (<= max-volunteers u50) (err u308))  ;; Reasonable limit
        (asserts! (> duration-blocks u0) (err u309))
        
        ;; Create search campaign
        (map-set search-campaigns search-id {
            lost-item-id: lost-item-id,
            coordinator: tx-sender,
            search-area: search-area,
            urgency-level: urgency,
            max-volunteers: max-volunteers,
            current-volunteers: u0,
            reward-pool: reward-pool,
            start-timestamp: current-block,
            end-timestamp: (+ current-block duration-blocks),
            status: "active",
            search-zones: (list),
            total-coverage: u0
        })
        
        ;; Create search zones
        (unwrap-panic (create-search-zones search-id zone-descriptions))
        
        ;; Initialize progress tracking
        (map-set search-progress search-id {
            search-id: search-id,
            zones-assigned: u0,
            zones-completed: u0,
            zones-in-progress: u0,
            total-volunteer-hours: u0,
            last-update: current-block,
            completion-percentage: u0
        })
        
        ;; Update indices
        (try! (update-coordinator-index tx-sender search-id))
        (try! (update-area-search-index search-area search-id))
        
        ;; Update counters
        (var-set next-search-id (+ search-id u1))
        (var-set total-searches (+ (var-get total-searches) u1))
        (var-set active-searches (+ (var-get active-searches) u1))
        
        (ok search-id)
    )
)

(define-private (create-search-zones (search-id uint) (zone-descriptions (list 20 (string-ascii 200))))
    (let ((current-zone-id (var-get next-zone-id)))
        (unwrap-panic (process-zone-list search-id zone-descriptions current-zone-id))
        (ok true)
    )
)

(define-private (process-zone-list (search-id uint) (zones (list 20 (string-ascii 200))) (start-zone-id uint))
    (let ((zone-count (len zones)))
        (var-set next-zone-id (+ start-zone-id zone-count))
        (ok true)
    )
)

(define-private (create-single-zone (zone-data {search-id: uint, description: (string-ascii 200), zone-id: uint}))
    (let ((zone-id (get zone-id zone-data)))
        (map-set search-zones zone-id {
            search-id: (get search-id zone-data),
            zone-description: (get description zone-data),
            assigned-volunteer: none,
            coverage-status: "unassigned",
            last-searched: u0,
            search-notes: "",
            priority-level: u3,  ;; Default medium priority
            estimated-time: u2   ;; Default 2 hours
        })
        zone-id
    )
)

(define-public (join-search-campaign (search-id uint))
    (let (
        (search-campaign (unwrap! (map-get? search-campaigns search-id) err-not-found))
        (volunteer-profile (unwrap! (map-get? volunteer-profiles tx-sender) err-unauthorized))
    )
        (asserts! (is-registered-volunteer tx-sender) err-unauthorized)
        (asserts! (has-sufficient-reputation tx-sender) err-insufficient-reputation)
        (asserts! (is-eq (get status search-campaign) "active") err-search-complete)
        (asserts! (< (get current-volunteers search-campaign) (get max-volunteers search-campaign)) (err u310))
        
        ;; Update search campaign volunteer count
        (map-set search-campaigns search-id (merge search-campaign {
            current-volunteers: (+ (get current-volunteers search-campaign) u1)
        }))
        
        ;; Update volunteer indices
        (try! (update-volunteer-search-index tx-sender search-id))
        (try! (increment-volunteer-stats tx-sender))
        
        (ok true)
    )
)

(define-public (assign-search-zone (search-id uint) (zone-id uint) (volunteer principal))
    (let (
        (search-campaign (unwrap! (map-get? search-campaigns search-id) err-not-found))
        (search-zone (unwrap! (map-get? search-zones zone-id) err-not-found))
        (current-block stacks-block-height)
    )
        (asserts! (is-eq tx-sender (get coordinator search-campaign)) err-unauthorized)
        (asserts! (is-eq (get search-id search-zone) search-id) err-invalid-zone)
        (asserts! (is-none (get assigned-volunteer search-zone)) err-already-assigned)
        (asserts! (is-registered-volunteer volunteer) err-unauthorized)
        
        ;; Update zone assignment
        (map-set search-zones zone-id (merge search-zone {
            assigned-volunteer: (some volunteer),
            coverage-status: "assigned"
        }))
        
        ;; Create assignment record
        (map-set search-assignments zone-id {
            volunteer: volunteer,
            search-id: search-id,
            zone-id: zone-id,
            assignment-timestamp: current-block,
            expected-completion: (+ current-block u720), ;; 5 hours default
            status: "assigned",
            progress-updates: (list),
            time-spent: u0
        })
        
        ;; Update progress tracking
        (let ((progress (unwrap! (map-get? search-progress search-id) err-not-found)))
            (map-set search-progress search-id (merge progress {
                zones-assigned: (+ (get zones-assigned progress) u1),
                zones-in-progress: (+ (get zones-in-progress progress) u1),
                last-update: current-block
            }))
        )
        
        (ok true)
    )
)

(define-public (update-search-progress 
    (zone-id uint)
    (progress-note (string-ascii 100))
    (time-spent uint)
    (completion-status (string-ascii 20))
)
    (let (
        (assignment (unwrap! (map-get? search-assignments zone-id) err-not-found))
        (search-zone (unwrap! (map-get? search-zones zone-id) err-not-found))
        (current-block stacks-block-height)
    )
        (asserts! (is-eq tx-sender (get volunteer assignment)) err-unauthorized)
        (asserts! (is-eq (get status assignment) "assigned") (err u311))
        
        ;; Update assignment with progress
        (map-set search-assignments zone-id (merge assignment {
            time-spent: (+ (get time-spent assignment) time-spent),
            status: completion-status
        }))
        
        ;; Update zone status
        (map-set search-zones zone-id (merge search-zone {
            coverage-status: completion-status,
            last-searched: current-block,
            search-notes: progress-note
        }))
        
        ;; Update overall progress if completed
        (if (is-eq completion-status "completed")
            (let (
                (search-id (get search-id assignment))
                (progress (unwrap! (map-get? search-progress search-id) err-not-found))
            )
                (map-set search-progress search-id (merge progress {
                    zones-completed: (+ (get zones-completed progress) u1),
                    zones-in-progress: (- (get zones-in-progress progress) u1),
                    total-volunteer-hours: (+ (get total-volunteer-hours progress) time-spent),
                    last-update: current-block,
                    completion-percentage: (/ (* (+ (get zones-completed progress) u1) u100) 
                                             (+ (get zones-assigned progress) (get zones-completed progress)))
                }))
                (ok true)
            )
            (ok true)
        )
    )
)

(define-public (complete-search-campaign (search-id uint))
    (let (
        (search-campaign (unwrap! (map-get? search-campaigns search-id) err-not-found))
        (progress (unwrap! (map-get? search-progress search-id) err-not-found))
    )
        (asserts! (is-eq tx-sender (get coordinator search-campaign)) err-unauthorized)
        (asserts! (is-eq (get status search-campaign) "active") err-search-complete)
        
        ;; Mark search as completed
        (map-set search-campaigns search-id (merge search-campaign {status: "completed"}))
        
        ;; Update active searches counter
        (var-set active-searches (- (var-get active-searches) u1))
        
        (ok true)
    )
)

;; Read-only Functions
(define-read-only (get-search-campaign (search-id uint))
    (map-get? search-campaigns search-id)
)

(define-read-only (get-search-zone (zone-id uint))
    (map-get? search-zones zone-id)
)

(define-read-only (get-volunteer-profile (volunteer principal))
    (map-get? volunteer-profiles volunteer)
)

(define-read-only (get-search-assignment (zone-id uint))
    (map-get? search-assignments zone-id)
)

(define-read-only (get-search-progress (search-id uint))
    (map-get? search-progress search-id)
)

(define-read-only (get-volunteer-searches (volunteer principal))
    (default-to (list) (map-get? volunteer-searches volunteer))
)

(define-read-only (get-area-searches (area (string-ascii 300)))
    (default-to (list) (map-get? area-searches area))
)

(define-read-only (get-coordinator-searches (coordinator principal))
    (default-to (list) (map-get? coordinator-searches coordinator))
)

(define-read-only (get-contract-stats)
    {
        total-searches: (var-get total-searches),
        total-volunteers: (var-get total-volunteers),
        active-searches: (var-get active-searches),
        next-search-id: (var-get next-search-id),
        next-zone-id: (var-get next-zone-id)
    }
)

