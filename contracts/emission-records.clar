;; Emission Records Smart Contract
;; A comprehensive system for logging and managing pollution emissions data from verified sensors

;; Constants
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-SENSOR-NOT-FOUND (err u101))
(define-constant ERR-SENSOR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-DATA (err u103))
(define-constant ERR-SENSOR-INACTIVE (err u104))
(define-constant ERR-INVALID-LOCATION (err u105))
(define-constant ERR-EMISSION-NOT-FOUND (err u106))

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Data structures
(define-map sensors
    { sensor-id: principal }
    {
        owner: principal,
        location: { x: uint, y: uint },
        sensor-type: (string-ascii 50),
        calibration-date: uint,
        active: bool,
        registration-block: uint
    }
)

(define-map emissions
    { emission-id: uint }
    {
        sensor-id: principal,
        timestamp: uint,
        location: { x: uint, y: uint },
        pollutant-type: (string-ascii 50),
        concentration: uint,
        measurement-unit: (string-ascii 20),
        verified: bool,
        block-height: uint
    }
)

(define-map sensor-emissions-count
    { sensor-id: principal }
    { count: uint }
)

(define-map location-emissions
    { location: { x: uint, y: uint } }
    { emission-ids: (list 100 uint) }
)

;; Counter for emission IDs
(define-data-var next-emission-id uint u1)

;; Administrative functions
(define-public (set-contract-owner (new-owner principal))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
        (ok (var-set contract-owner new-owner))
    )
)

;; Sensor registration functions
(define-public (register-sensor
    (sensor-id principal)
    (owner principal)
    (location { x: uint, y: uint })
    (sensor-type (string-ascii 50))
    (calibration-date uint)
)
    (begin
        ;; Validate that sensor doesn't already exist
        (asserts! (is-none (map-get? sensors { sensor-id: sensor-id })) ERR-SENSOR-ALREADY-EXISTS)
        
        ;; Validate location coordinates
        (asserts! (and (> (get x location) u0) (> (get y location) u0)) ERR-INVALID-LOCATION)
        
        ;; Validate inputs
        (asserts! (> (len sensor-type) u0) ERR-INVALID-DATA)
        (asserts! (> calibration-date u0) ERR-INVALID-DATA)
        
        ;; Register the sensor
        (map-set sensors
            { sensor-id: sensor-id }
            {
                owner: owner,
                location: location,
                sensor-type: sensor-type,
                calibration-date: calibration-date,
                active: true,
                registration-block: stacks-block-height
            }
        )
        
        ;; Initialize emissions counter
        (map-set sensor-emissions-count
            { sensor-id: sensor-id }
            { count: u0 }
        )
        
        (ok sensor-id)
    )
)

(define-public (deactivate-sensor (sensor-id principal))
    (let ((sensor-data (unwrap! (map-get? sensors { sensor-id: sensor-id }) ERR-SENSOR-NOT-FOUND)))
        (begin
            ;; Only owner or contract owner can deactivate
            (asserts! (or 
                (is-eq tx-sender (get owner sensor-data))
                (is-eq tx-sender (var-get contract-owner))
            ) ERR-UNAUTHORIZED)
            
            (map-set sensors
                { sensor-id: sensor-id }
                (merge sensor-data { active: false })
            )
            (ok true)
        )
    )
)

(define-public (activate-sensor (sensor-id principal))
    (let ((sensor-data (unwrap! (map-get? sensors { sensor-id: sensor-id }) ERR-SENSOR-NOT-FOUND)))
        (begin
            ;; Only owner or contract owner can activate
            (asserts! (or 
                (is-eq tx-sender (get owner sensor-data))
                (is-eq tx-sender (var-get contract-owner))
            ) ERR-UNAUTHORIZED)
            
            (map-set sensors
                { sensor-id: sensor-id }
                (merge sensor-data { active: true })
            )
            (ok true)
        )
    )
)

;; Emissions logging functions
(define-public (record-emission
    (sensor-id principal)
    (pollutant-type (string-ascii 50))
    (concentration uint)
    (measurement-unit (string-ascii 20))
    (location { x: uint, y: uint })
)
    (let (
        (sensor-data (unwrap! (map-get? sensors { sensor-id: sensor-id }) ERR-SENSOR-NOT-FOUND))
        (emission-id (var-get next-emission-id))
        (current-count (default-to { count: u0 } (map-get? sensor-emissions-count { sensor-id: sensor-id })))
    )
        (begin
            ;; Validate sensor is active
            (asserts! (get active sensor-data) ERR-SENSOR-INACTIVE)
            
            ;; Validate caller is sensor owner or contract owner
            (asserts! (or 
                (is-eq tx-sender (get owner sensor-data))
                (is-eq tx-sender (var-get contract-owner))
            ) ERR-UNAUTHORIZED)
            
            ;; Validate data
            (asserts! (> (len pollutant-type) u0) ERR-INVALID-DATA)
            (asserts! (> concentration u0) ERR-INVALID-DATA)
            (asserts! (> (len measurement-unit) u0) ERR-INVALID-DATA)
            (asserts! (and (> (get x location) u0) (> (get y location) u0)) ERR-INVALID-LOCATION)
            
            ;; Record the emission
            (map-set emissions
                { emission-id: emission-id }
                {
                    sensor-id: sensor-id,
                    timestamp: (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))),
                    location: location,
                    pollutant-type: pollutant-type,
                    concentration: concentration,
                    measurement-unit: measurement-unit,
                    verified: true,
                    block-height: stacks-block-height
                }
            )
            
            ;; Update sensor emission count
            (map-set sensor-emissions-count
                { sensor-id: sensor-id }
                { count: (+ (get count current-count) u1) }
            )
            
            ;; Update location emissions tracking
            (update-location-emissions location emission-id)
            
            ;; Increment emission ID counter
            (var-set next-emission-id (+ emission-id u1))
            
            (ok emission-id)
        )
    )
)

;; Helper function to update location emissions
(define-private (update-location-emissions (location { x: uint, y: uint }) (emission-id uint))
    (let ((current-emissions (default-to (list) (get emission-ids (map-get? location-emissions { location: location })))))
        (begin
            (map-set location-emissions
                { location: location }
                { emission-ids: (default-to (list) (as-max-len? (append current-emissions emission-id) u100)) }
            )
            true
        )
    )
)

;; Data retrieval functions
(define-read-only (get-sensor-info (sensor-id principal))
    (map-get? sensors { sensor-id: sensor-id })
)

(define-read-only (get-emission-data (emission-id uint))
    (map-get? emissions { emission-id: emission-id })
)

(define-read-only (get-sensor-emission-count (sensor-id principal))
    (default-to { count: u0 } (map-get? sensor-emissions-count { sensor-id: sensor-id }))
)

(define-read-only (get-emissions-by-location (location { x: uint, y: uint }))
    (match (map-get? location-emissions { location: location })
        location-data (get emission-ids location-data)
        (list)
    )
)

(define-read-only (is-sensor-active (sensor-id principal))
    (match (map-get? sensors { sensor-id: sensor-id })
        sensor-data (get active sensor-data)
        false
    )
)

(define-read-only (get-contract-owner)
    (var-get contract-owner)
)

(define-read-only (get-total-emissions)
    (- (var-get next-emission-id) u1)
)

;; Verification functions
(define-public (verify-emission (emission-id uint))
    (let ((emission-data (unwrap! (map-get? emissions { emission-id: emission-id }) ERR-EMISSION-NOT-FOUND)))
        (begin
            ;; Only contract owner can verify emissions
            (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
            
            (map-set emissions
                { emission-id: emission-id }
                (merge emission-data { verified: true })
            )
            (ok true)
        )
    )
)

(define-read-only (is-emission-verified (emission-id uint))
    (match (map-get? emissions { emission-id: emission-id })
        emission-data (get verified emission-data)
        false
    )
)

;; title: emission-records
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

