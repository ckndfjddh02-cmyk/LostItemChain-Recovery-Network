;; honest-finder-rewards
;; Token rewards for people returning lost items and community members helping with searches
;; This contract manages the token economy, reward distribution, reputation systems, and
;; incentive mechanisms that encourage honest behavior in the lost item recovery network.

;; Recovery Token (Custom Fungible Token)

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u400))
(define-constant err-not-found (err u401))
(define-constant err-unauthorized (err u402))
(define-constant err-insufficient-balance (err u403))
(define-constant err-invalid-amount (err u404))
(define-constant err-reward-already-claimed (err u405))
(define-constant err-invalid-recipient (err u406))
(define-constant err-token-transfer-failed (err u407))
(define-constant token-name "Recovery Token")
(define-constant token-symbol "RT")
(define-constant token-decimals u6)
(define-constant initial-supply u100000000000000) ;; 100M tokens

;; Reward Constants
(define-constant base-finder-reward u1000000) ;; 1 RT base reward
(define-constant search-participation-reward u100000) ;; 0.1 RT per search participation
(define-constant verification-reward u50000) ;; 0.05 RT for verification
(define-constant reputation-multiplier u10) ;; Multiplier for high reputation users

;; Data Variables
(define-data-var token-total-supply uint initial-supply)
(define-data-var total-rewards-distributed uint u0)
(define-data-var total-participants uint u0)
(define-data-var reward-pool-balance uint u0)

;; Token balances and allowances
(define-map token-balances principal uint)
(define-map token-allowances {owner: principal, spender: principal} uint)

;; Reward Structures
(define-map reward-claims uint {
    claimant: principal,
    reward-type: (string-ascii 30),
    amount: uint,
    item-id: (optional uint),
    search-id: (optional uint),
    timestamp: uint,
    status: (string-ascii 20),
    reputation-bonus: uint,
    verification-required: bool
})

;; User Reputation and Rewards
(define-map user-reputation principal {
    total-reputation: uint,
    items-returned: uint,
    searches-participated: uint,
    verifications-completed: uint,
    rewards-earned: uint,
    reputation-level: uint,
    trust-score: uint,
    last-activity: uint
})

;; Staking and Bonding
(define-map user-stakes principal {
    staked-amount: uint,
    stake-timestamp: uint,
    lock-period: uint,
    reward-multiplier: uint,
    is-active: bool
})

;; Reward Distribution History
(define-map reward-history uint {
    recipient: principal,
    amount: uint,
    reward-type: (string-ascii 30),
    distribution-timestamp: uint,
    transaction-id: uint
})

;; Indexing Maps
(define-data-var next-reward-id uint u1)
(define-data-var next-distribution-id uint u1)
(define-map user-reward-claims principal (list 100 uint))
(define-map pending-rewards principal uint)
(define-map reputation-tiers uint {min-reputation: uint, multiplier: uint, tier-name: (string-ascii 20)})

;; Initialize reputation tiers
(map-set reputation-tiers u1 {min-reputation: u0, multiplier: u100, tier-name: "Newcomer"})
(map-set reputation-tiers u2 {min-reputation: u100, multiplier: u110, tier-name: "Helper"})
(map-set reputation-tiers u3 {min-reputation: u500, multiplier: u125, tier-name: "Trusted"})
(map-set reputation-tiers u4 {min-reputation: u1000, multiplier: u150, tier-name: "Guardian"})
(map-set reputation-tiers u5 {min-reputation: u2500, multiplier: u200, tier-name: "Legend"})

;; Initialize contract owner balance
(map-set token-balances contract-owner initial-supply)

;; SIP-010 Token Implementation
(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
    (begin
        (asserts! (or (is-eq tx-sender sender) (is-eq contract-caller sender)) err-unauthorized)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (not (is-eq sender recipient)) err-invalid-recipient)
        
        (let (
            (sender-balance (default-to u0 (map-get? token-balances sender)))
            (recipient-balance (default-to u0 (map-get? token-balances recipient)))
        )
            (asserts! (>= sender-balance amount) err-insufficient-balance)
            
            (map-set token-balances sender (- sender-balance amount))
            (map-set token-balances recipient (+ recipient-balance amount))
            
            (print {action: "transfer", sender: sender, recipient: recipient, amount: amount, memo: memo})
            (ok true)
        )
    )
)

(define-read-only (get-name)
    (ok token-name)
)

(define-read-only (get-symbol)
    (ok token-symbol)
)

(define-read-only (get-decimals)
    (ok token-decimals)
)

(define-read-only (get-balance (account principal))
    (ok (default-to u0 (map-get? token-balances account)))
)

(define-read-only (get-total-supply)
    (ok (var-get token-total-supply))
)

(define-read-only (get-token-uri)
    (ok none)
)

;; Helper Functions
(define-private (get-user-reputation-level (user principal))
    (match (map-get? user-reputation user)
        rep-data (
            let ((total-rep (get total-reputation rep-data)))
                (if (>= total-rep u2500) u5
                (if (>= total-rep u1000) u4
                (if (>= total-rep u500) u3
                (if (>= total-rep u100) u2
                u1))))
        )
        u1
    )
)

(define-private (get-reputation-multiplier (user principal))
    (let ((tier-level (get-user-reputation-level user)))
        (match (map-get? reputation-tiers tier-level)
            tier-data (get multiplier tier-data)
            u100
        )
    )
)

(define-private (calculate-reward-with-reputation (base-amount uint) (user principal))
    (let (
        (multiplier (get-reputation-multiplier user))
        (stake-bonus (get-stake-multiplier user))
    )
        (/ (* base-amount multiplier stake-bonus) u10000)
    )
)

(define-private (get-stake-multiplier (user principal))
    (match (map-get? user-stakes user)
        stake-data (if (get is-active stake-data) 
                      (get reward-multiplier stake-data) 
                      u100)
        u100
    )
)

(define-private (update-user-reputation (user principal) (rep-increase uint) (activity-type (string-ascii 20)))
    (let (
        (current-rep (default-to {total-reputation: u0, items-returned: u0, searches-participated: u0, 
                                 verifications-completed: u0, rewards-earned: u0, reputation-level: u1, 
                                 trust-score: u50, last-activity: u0} 
                                (map-get? user-reputation user)))
    )
        (map-set user-reputation user (merge current-rep {
            total-reputation: (+ (get total-reputation current-rep) rep-increase),
            reputation-level: (get-user-reputation-level user),
            trust-score: (if (> (+ (get trust-score current-rep) (/ rep-increase u10)) u100) u100 (+ (get trust-score current-rep) (/ rep-increase u10))),
            last-activity: stacks-block-height
        }))
        (ok true)
    )
)

;; Public Reward Functions
(define-public (claim-finder-reward (item-id uint) (finder principal))
    (let (
        (reward-id (var-get next-reward-id))
        (base-reward base-finder-reward)
        (calculated-reward (calculate-reward-with-reputation base-reward finder))
        (current-block stacks-block-height)
    )
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized) ;; Only contract can call this
        
        ;; Create reward claim
        (map-set reward-claims reward-id {
            claimant: finder,
            reward-type: "item-return",
            amount: calculated-reward,
            item-id: (some item-id),
            search-id: none,
            timestamp: current-block,
            status: "pending",
            reputation-bonus: (- calculated-reward base-reward),
            verification-required: true
        })
        
        ;; Update pending rewards
        (let ((current-pending (default-to u0 (map-get? pending-rewards finder))))
            (map-set pending-rewards finder (+ current-pending calculated-reward))
        )
        
        ;; Update indices
        (var-set next-reward-id (+ reward-id u1))
        
        (ok reward-id)
    )
)

(define-public (claim-search-participation-reward (search-id uint) (participant principal))
    (let (
        (reward-id (var-get next-reward-id))
        (base-reward search-participation-reward)
        (calculated-reward (calculate-reward-with-reputation base-reward participant))
        (current-block stacks-block-height)
    )
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized) ;; Only contract can call this
        
        ;; Create reward claim
        (map-set reward-claims reward-id {
            claimant: participant,
            reward-type: "search-participation",
            amount: calculated-reward,
            item-id: none,
            search-id: (some search-id),
            timestamp: current-block,
            status: "approved",
            reputation-bonus: (- calculated-reward base-reward),
            verification-required: false
        })
        
        ;; Distribute reward immediately for search participation
        (try! (distribute-reward reward-id))
        
        ;; Update user stats
        (let (
            (user-rep (default-to {total-reputation: u0, items-returned: u0, searches-participated: u0, 
                                  verifications-completed: u0, rewards-earned: u0, reputation-level: u1, 
                                  trust-score: u50, last-activity: u0} 
                                 (map-get? user-reputation participant)))
        )
            (map-set user-reputation participant (merge user-rep {
                searches-participated: (+ (get searches-participated user-rep) u1),
                rewards-earned: (+ (get rewards-earned user-rep) calculated-reward)
            }))
        )
        
        (unwrap-panic (update-user-reputation participant u25 "search"))
        (var-set next-reward-id (+ reward-id u1))
        
        (ok reward-id)
    )
)

(define-public (approve-reward-claim (reward-id uint))
    (let ((reward-claim (unwrap! (map-get? reward-claims reward-id) err-not-found)))
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (is-eq (get status reward-claim) "pending") err-reward-already-claimed)
        
        ;; Update claim status
        (map-set reward-claims reward-id (merge reward-claim {status: "approved"}))
        
        ;; Distribute the reward
        (try! (distribute-reward reward-id))
        
        (ok true)
    )
)

(define-private (distribute-reward (reward-id uint))
    (let (
        (reward-claim (unwrap! (map-get? reward-claims reward-id) err-not-found))
        (recipient (get claimant reward-claim))
        (amount (get amount reward-claim))
        (distribution-id (var-get next-distribution-id))
    )
        ;; Transfer tokens from contract to recipient
        (try! (transfer amount contract-owner recipient none))
        
        ;; Record distribution
        (map-set reward-history distribution-id {
            recipient: recipient,
            amount: amount,
            reward-type: (get reward-type reward-claim),
            distribution-timestamp: stacks-block-height,
            transaction-id: reward-id
        })
        
        ;; Update claim status
        (map-set reward-claims reward-id (merge reward-claim {status: "distributed"}))
        
        ;; Update pending rewards
        (let ((current-pending (default-to u0 (map-get? pending-rewards recipient))))
            (map-set pending-rewards recipient (- current-pending amount))
        )
        
        ;; Update totals
        (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) amount))
        (var-set next-distribution-id (+ distribution-id u1))
        
        (ok true)
    )
)

(define-public (stake-tokens (amount uint) (lock-blocks uint))
    (let (
        (current-balance (default-to u0 (map-get? token-balances tx-sender)))
        (multiplier (if (>= lock-blocks u52560) u150  ;; 1 year = 50% bonus
                    (if (>= lock-blocks u26280) u125  ;; 6 months = 25% bonus
                    (if (>= lock-blocks u8760) u110   ;; 1 month = 10% bonus
                    u100))))  ;; No bonus for less than 1 month
    )
        (asserts! (>= current-balance amount) err-insufficient-balance)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (>= lock-blocks u1440) err-invalid-amount) ;; Minimum 1 day
        
        ;; Transfer tokens to stake
        (try! (transfer amount tx-sender contract-owner none))
        
        ;; Record stake
        (map-set user-stakes tx-sender {
            staked-amount: amount,
            stake-timestamp: stacks-block-height,
            lock-period: lock-blocks,
            reward-multiplier: multiplier,
            is-active: true
        })
        
        (ok true)
    )
)

(define-public (unstake-tokens)
    (let (
        (stake-data (unwrap! (map-get? user-stakes tx-sender) err-not-found))
        (unlock-height (+ (get stake-timestamp stake-data) (get lock-period stake-data)))
    )
        (asserts! (get is-active stake-data) err-not-found)
        (asserts! (>= stacks-block-height unlock-height) (err u408)) ;; Stake not yet unlocked
        
        ;; Return staked tokens
        (try! (transfer (get staked-amount stake-data) contract-owner tx-sender none))
        
        ;; Deactivate stake
        (map-set user-stakes tx-sender (merge stake-data {is-active: false}))
        
        (ok (get staked-amount stake-data))
    )
)

;; Admin Functions
(define-public (mint-tokens (recipient principal) (amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (> amount u0) err-invalid-amount)
        
        ;; Update recipient balance
        (let ((current-balance (default-to u0 (map-get? token-balances recipient))))
            (map-set token-balances recipient (+ current-balance amount))
        )
        
        ;; Update total supply
        (var-set token-total-supply (+ (var-get token-total-supply) amount))
        
        (print {action: "mint", recipient: recipient, amount: amount})
        (ok true)
    )
)

(define-public (set-reward-pool-balance (amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (var-set reward-pool-balance amount)
        (ok true)
    )
)

;; Read-only Functions
(define-read-only (get-reward-claim (reward-id uint))
    (map-get? reward-claims reward-id)
)

(define-read-only (get-user-reputation-data (user principal))
    (default-to {total-reputation: u0, items-returned: u0, searches-participated: u0, 
                verifications-completed: u0, rewards-earned: u0, reputation-level: u1, 
                trust-score: u50, last-activity: u0}
               (map-get? user-reputation user))
)

(define-read-only (get-user-stake (user principal))
    (map-get? user-stakes user)
)

(define-read-only (get-pending-rewards (user principal))
    (default-to u0 (map-get? pending-rewards user))
)

(define-read-only (get-reward-distribution (distribution-id uint))
    (map-get? reward-history distribution-id)
)

(define-read-only (get-reputation-tier (tier-level uint))
    (map-get? reputation-tiers tier-level)
)

(define-read-only (get-contract-stats)
    {
        total-supply: (var-get token-total-supply),
        total-rewards-distributed: (var-get total-rewards-distributed),
        reward-pool-balance: (var-get reward-pool-balance),
        total-participants: (var-get total-participants),
        next-reward-id: (var-get next-reward-id)
    }
)

