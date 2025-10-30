;; risk-scoring.clar
;; Behavioral features, device fingerprinting, graph checks
;; Fraud prevention and risk assessment for marketplace transactions

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-USER-NOT-FOUND (err u101))
(define-constant ERR-INVALID-SCORE (err u102))
(define-constant ERR-DEVICE-NOT-FOUND (err u103))
(define-constant ERR-INVALID-DATA (err u104))
(define-constant ERR-THRESHOLD-EXCEEDED (err u105))

;; Risk level constants
(define-constant RISK-LOW u0)
(define-constant RISK-MEDIUM u1)
(define-constant RISK-HIGH u2)
(define-constant RISK-CRITICAL u3)

;; Velocity period (in blocks)
(define-constant VELOCITY-PERIOD u144)  ;; ~24 hours

;; Data Variables
(define-data-var user-nonce uint u0)
(define-data-var device-nonce uint u0)

;; Data Maps

;; User risk profiles
(define-map user-profiles
    { user-id: uint, marketplace: principal }
    {
        user-address: principal,
        risk-score: uint,              ;; 0-100
        risk-level: uint,
        total-transactions: uint,
        successful-transactions: uint,
        disputed-transactions: uint,
        account-age: uint,
        last-activity: uint,
        is-flagged: bool
    }
)

;; Device fingerprints
(define-map device-fingerprints
    { device-hash: (buff 32), marketplace: principal }
    {
        device-id: uint,
        first-seen: uint,
        last-seen: uint,
        associated-users: uint,
        flagged-count: uint,
        is-suspicious: bool
    }
)

;; User-device associations
(define-map user-devices
    { user-id: uint, device-hash: (buff 32), marketplace: principal }
    {
        first-associated: uint,
        transaction-count: uint,
        last-used: uint
    }
)

;; Behavioral patterns
(define-map behavioral-patterns
    { user-id: uint, marketplace: principal }
    {
        avg-transaction-amount: uint,
        transaction-frequency: uint,
        unusual-activity-count: uint,
        high-value-count: uint,
        velocity-violations: uint,
        pattern-score: uint           ;; 0-100
    }
)

;; Velocity tracking
(define-map velocity-tracker
    { user-id: uint, period-start: uint, marketplace: principal }
    {
        transaction-count: uint,
        total-amount: uint,
        unique-devices: uint
    }
)

;; Graph relationships
(define-map user-relationships
    { user-a: uint, user-b: uint, marketplace: principal }
    {
        shared-devices: uint,
        shared-transactions: uint,
        connection-strength: uint,    ;; 0-100
        is-flagged: bool
    }
)

;; Risk thresholds per marketplace
(define-map risk-thresholds
    { marketplace: principal }
    {
        low-threshold: uint,
        medium-threshold: uint,
        high-threshold: uint,
        auto-block-threshold: uint
    }
)

;; Read-only functions

(define-read-only (get-user-profile (user-id uint) (marketplace principal))
    (map-get? user-profiles { user-id: user-id, marketplace: marketplace })
)

(define-read-only (get-device-fingerprint (device-hash (buff 32)) (marketplace principal))
    (map-get? device-fingerprints { device-hash: device-hash, marketplace: marketplace })
)

(define-read-only (get-behavioral-pattern (user-id uint) (marketplace principal))
    (map-get? behavioral-patterns { user-id: user-id, marketplace: marketplace })
)

(define-read-only (get-user-device (user-id uint) (device-hash (buff 32)) (marketplace principal))
    (map-get? user-devices { user-id: user-id, device-hash: device-hash, marketplace: marketplace })
)

(define-read-only (get-relationship (user-a uint) (user-b uint) (marketplace principal))
    (map-get? user-relationships { user-a: user-a, user-b: user-b, marketplace: marketplace })
)

(define-read-only (get-velocity (user-id uint) (period-start uint) (marketplace principal))
    (map-get? velocity-tracker { user-id: user-id, period-start: period-start, marketplace: marketplace })
)

(define-read-only (get-risk-thresholds (marketplace principal))
    (map-get? risk-thresholds { marketplace: marketplace })
)

(define-read-only (get-user-count)
    (ok (var-get user-nonce))
)

;; Calculate risk level from score
(define-read-only (calculate-risk-level (score uint))
    (if (<= score u30)
        (ok RISK-LOW)
        (if (<= score u70)
            (ok RISK-MEDIUM)
            (if (<= score u90)
                (ok RISK-HIGH)
                (ok RISK-CRITICAL)
            )
        )
    )
)

;; Check if user should be blocked
(define-read-only (should-block-user (user-id uint) (marketplace principal))
    (match (get-user-profile user-id marketplace)
        profile
            (let
                (
                    (thresholds (default-to 
                        { low-threshold: u30, medium-threshold: u70, high-threshold: u90, auto-block-threshold: u95 }
                        (get-risk-thresholds marketplace)
                    ))
                )
                (ok (or 
                    (>= (get risk-score profile) (get auto-block-threshold thresholds))
                    (get is-flagged profile)
                ))
            )
        (ok false)
    )
)

;; Public functions

;; Register a new user
(define-public (register-user (user-address principal))
    (let
        (
            (new-user-id (var-get user-nonce))
            (marketplace tx-sender)
        )
        (map-set user-profiles
            { user-id: new-user-id, marketplace: marketplace }
            {
                user-address: user-address,
                risk-score: u50,              ;; Start with medium risk
                risk-level: RISK-MEDIUM,
                total-transactions: u0,
                successful-transactions: u0,
                disputed-transactions: u0,
                account-age: stacks-block-height,
                last-activity: stacks-block-height,
                is-flagged: false
            }
        )
        
        ;; Initialize behavioral patterns
        (map-set behavioral-patterns
            { user-id: new-user-id, marketplace: marketplace }
            {
                avg-transaction-amount: u0,
                transaction-frequency: u0,
                unusual-activity-count: u0,
                high-value-count: u0,
                velocity-violations: u0,
                pattern-score: u50
            }
        )
        
        (var-set user-nonce (+ new-user-id u1))
        (ok new-user-id)
    )
)

;; Register device fingerprint
(define-public (register-device (device-hash (buff 32)))
    (let
        (
            (marketplace tx-sender)
            (existing-device (get-device-fingerprint device-hash marketplace))
        )
        (match existing-device
            device
                ;; Device already exists, update last-seen
                (begin
                    (map-set device-fingerprints
                        { device-hash: device-hash, marketplace: marketplace }
                        (merge device { last-seen: stacks-block-height })
                    )
                    (ok (get device-id device))
                )
            ;; New device
            (let
                (
                    (new-device-id (var-get device-nonce))
                )
                (map-set device-fingerprints
                    { device-hash: device-hash, marketplace: marketplace }
                    {
                        device-id: new-device-id,
                        first-seen: stacks-block-height,
                        last-seen: stacks-block-height,
                        associated-users: u0,
                        flagged-count: u0,
                        is-suspicious: false
                    }
                )
                (var-set device-nonce (+ new-device-id u1))
                (ok new-device-id)
            )
        )
    )
)

;; Associate user with device
(define-public (associate-user-device (user-id uint) (device-hash (buff 32)))
    (let
        (
            (marketplace tx-sender)
            (existing-assoc (get-user-device user-id device-hash marketplace))
        )
        ;; Verify user exists
        (asserts! (is-some (get-user-profile user-id marketplace)) ERR-USER-NOT-FOUND)
        
        (match existing-assoc
            assoc
                ;; Update existing association
                (begin
                    (map-set user-devices
                        { user-id: user-id, device-hash: device-hash, marketplace: marketplace }
                        (merge assoc {
                            transaction-count: (+ (get transaction-count assoc) u1),
                            last-used: stacks-block-height
                        })
                    )
                    (ok true)
                )
            ;; New association
            (begin
                (map-set user-devices
                    { user-id: user-id, device-hash: device-hash, marketplace: marketplace }
                    {
                        first-associated: stacks-block-height,
                        transaction-count: u1,
                        last-used: stacks-block-height
                    }
                )
                ;; Update device's associated-users count
                (match (get-device-fingerprint device-hash marketplace)
                    device
                        (map-set device-fingerprints
                            { device-hash: device-hash, marketplace: marketplace }
                            (merge device { associated-users: (+ (get associated-users device) u1) })
                        )
                    true
                )
                (ok true)
            )
        )
    )
)

;; Update risk score
(define-public (update-risk-score (user-id uint) (new-score uint))
    (let
        (
            (marketplace tx-sender)
            (profile (unwrap! (get-user-profile user-id marketplace) ERR-USER-NOT-FOUND))
        )
        ;; Validate score
        (asserts! (<= new-score u100) ERR-INVALID-SCORE)
        
        (let
            (
                (new-risk-level (unwrap! (calculate-risk-level new-score) ERR-INVALID-SCORE))
            )
            (map-set user-profiles
                { user-id: user-id, marketplace: marketplace }
                (merge profile {
                    risk-score: new-score,
                    risk-level: new-risk-level,
                    last-activity: stacks-block-height
                })
            )
            (ok new-score)
        )
    )
)

;; Record transaction for risk analysis
(define-public (record-transaction (user-id uint) (amount uint) (is-successful bool))
    (let
        (
            (marketplace tx-sender)
            (profile (unwrap! (get-user-profile user-id marketplace) ERR-USER-NOT-FOUND))
            (behavior (unwrap! (get-behavioral-pattern user-id marketplace) ERR-USER-NOT-FOUND))
        )
        ;; Update profile
        (map-set user-profiles
            { user-id: user-id, marketplace: marketplace }
            (merge profile {
                total-transactions: (+ (get total-transactions profile) u1),
                successful-transactions: (if is-successful 
                    (+ (get successful-transactions profile) u1)
                    (get successful-transactions profile)
                ),
                last-activity: stacks-block-height
            })
        )
        
        ;; Update behavioral patterns
        (let
            (
                (total-tx (+ (get total-transactions profile) u1))
                (new-avg (/ (+ (* (get avg-transaction-amount behavior) (get total-transactions profile)) amount) total-tx))
            )
            (map-set behavioral-patterns
                { user-id: user-id, marketplace: marketplace }
                (merge behavior {
                    avg-transaction-amount: new-avg,
                    transaction-frequency: (+ (get transaction-frequency behavior) u1),
                    high-value-count: (if (> amount (* new-avg u2))
                        (+ (get high-value-count behavior) u1)
                        (get high-value-count behavior)
                    )
                })
            )
        )
        
        (ok true)
    )
)

;; Flag user as suspicious
(define-public (flag-user (user-id uint) (reason (string-ascii 100)))
    (let
        (
            (marketplace tx-sender)
            (profile (unwrap! (get-user-profile user-id marketplace) ERR-USER-NOT-FOUND))
        )
        (map-set user-profiles
            { user-id: user-id, marketplace: marketplace }
            (merge profile { is-flagged: true })
        )
        (ok true)
    )
)

;; Flag device as suspicious
(define-public (flag-device (device-hash (buff 32)))
    (let
        (
            (marketplace tx-sender)
            (device (unwrap! (get-device-fingerprint device-hash marketplace) ERR-DEVICE-NOT-FOUND))
        )
        (map-set device-fingerprints
            { device-hash: device-hash, marketplace: marketplace }
            (merge device {
                is-suspicious: true,
                flagged-count: (+ (get flagged-count device) u1)
            })
        )
        (ok true)
    )
)

;; Set risk thresholds for marketplace
(define-public (set-risk-thresholds (low uint) (medium uint) (high uint) (auto-block uint))
    (let
        (
            (marketplace tx-sender)
        )
        (asserts! (and (<= low u100) (<= medium u100) (<= high u100) (<= auto-block u100)) ERR-INVALID-SCORE)
        (asserts! (and (< low medium) (< medium high) (< high auto-block)) ERR-INVALID-SCORE)
        
        (map-set risk-thresholds
            { marketplace: marketplace }
            {
                low-threshold: low,
                medium-threshold: medium,
                high-threshold: high,
                auto-block-threshold: auto-block
            }
        )
        (ok true)
    )
)

;; Record user relationship (graph analysis)
(define-public (record-relationship (user-a uint) (user-b uint) (shared-devices uint))
    (let
        (
            (marketplace tx-sender)
        )
        ;; Verify both users exist
        (asserts! (is-some (get-user-profile user-a marketplace)) ERR-USER-NOT-FOUND)
        (asserts! (is-some (get-user-profile user-b marketplace)) ERR-USER-NOT-FOUND)
        
        (let
            (
                (connection-strength (if (> shared-devices u2) u80 u40))
            )
            (map-set user-relationships
                { user-a: user-a, user-b: user-b, marketplace: marketplace }
                {
                    shared-devices: shared-devices,
                    shared-transactions: u0,
                    connection-strength: connection-strength,
                    is-flagged: (> shared-devices u3)
                }
            )
            (ok connection-strength)
        )
    )
)

;; Initialize contract
(begin
    (var-set user-nonce u0)
    (var-set device-nonce u0)
)

;; title: risk-scoring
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

