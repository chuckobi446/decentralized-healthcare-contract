;; Decentralized Healthcare - Patient Records System
;; A comprehensive smart contract for secure patient data management

;; ===========================================
;; CONSTANTS AND ERROR CODES
;; ===========================================

(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-emergency-only (err u105))
(define-constant err-provider-not-authorized (err u106))
(define-constant err-insufficient-permissions (err u107))

;; ===========================================
;; DATA STRUCTURES
;; ===========================================

;; Patient registration and basic information
(define-map patients
  { patient-id: principal }
  {
    encrypted-data-hash: (buff 32),
    emergency-contacts: (list 5 principal),
    registration-date: uint,
    last-updated: uint,
    is-active: bool,
    insurance-provider: (optional principal),
    primary-care-provider: (optional principal)
  }
)

;; Healthcare provider authorizations
(define-map provider-authorizations
  { patient-id: principal, provider-id: principal }
  {
    can-read: bool,
    can-write: bool,
    can-emergency-access: bool,
    authorized-date: uint,
    expiration-date: (optional uint),
    authorization-scope: (string-ascii 50)
  }
)

;; Medical records with versioning
(define-map medical-records
  { patient-id: principal, record-id: (buff 32) }
  {
    encrypted-data: (buff 256),
    record-type: (string-ascii 20),
    created-by: principal,
    created-date: uint,
    record-hash: (buff 32),
    version: uint,
    is-emergency: bool
  }
)

;; Access logs for audit trail
(define-map access-logs
  { log-id: (buff 32) }
  {
    patient-id: principal,
    accessor: principal,
    access-type: (string-ascii 20),
    timestamp: uint,
    ip-hash: (buff 32),
    action-description: (string-ascii 100)
  }
)

;; Emergency access registry
(define-map emergency-access
  { patient-id: principal }
  {
    is-emergency-active: bool,
    activated-by: principal,
    activation-time: uint,
    emergency-providers: (list 10 principal),
    emergency-reason: (string-ascii 100)
  }
)

;; Provider reputation and credentials
(define-map healthcare-providers
  { provider-id: principal }
  {
    license-number: (string-ascii 50),
    specialization: (string-ascii 50),
    verification-status: bool,
    reputation-score: uint,
    total-patients: uint,
    registration-date: uint
  }
)

;; ===========================================
;; DATA VARIABLES
;; ===========================================

(define-data-var next-record-id uint u1)
(define-data-var total-patients uint u0)
(define-data-var total-records uint u0)
(define-data-var contract-paused bool false)
(define-data-var emergency-mode bool false)

;; ===========================================
;; PRIVATE FUNCTIONS
;; ===========================================

(define-private (generate-record-id)
  (let ((current-id (var-get next-record-id)))
    (var-set next-record-id (+ current-id u1))
    (sha256 (concat (unwrap-panic (to-consensus-buff? current-id)) (unwrap-panic (to-consensus-buff? block-height))))
  )
)

(define-private (log-access (patient-id principal) (access-type (string-ascii 20)) (description (string-ascii 100)))
  (let ((log-id (sha256 (concat (unwrap-panic (to-consensus-buff? patient-id)) 
                               (unwrap-panic (to-consensus-buff? block-height))
                               (unwrap-panic (to-consensus-buff? tx-sender))))))
    (map-set access-logs
      { log-id: log-id }
      {
        patient-id: patient-id,
        accessor: tx-sender,
        access-type: access-type,
        timestamp: block-height,
        ip-hash: (sha256 "unknown-ip"), ;; In production, this would be actual IP hash
        action-description: description
      }
    )
  )
)

(define-private (is-authorized-provider (patient-id principal) (provider-id principal) (required-permission (string-ascii 10)))
  (match (map-get? provider-authorizations { patient-id: patient-id, provider-id: provider-id })
    auth-info
    (if (is-eq required-permission "read")
      (get can-read auth-info)
      (if (is-eq required-permission "write")
        (get can-write auth-info)
        (if (is-eq required-permission "emergency")
          (get can-emergency-access auth-info)
          false
        )
      )
    )
    false
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - PATIENT MANAGEMENT
;; ===========================================

;; Register a new patient
(define-public (register-patient 
  (encrypted-data-hash (buff 32))
  (emergency-contacts (list 5 principal))
  (insurance-provider (optional principal))
  (primary-care-provider (optional principal)))
  
  (if (var-get contract-paused)
    err-unauthorized
    (if (is-some (map-get? patients { patient-id: tx-sender }))
      err-already-exists
      (begin
        (map-set patients
          { patient-id: tx-sender }
          {
            encrypted-data-hash: encrypted-data-hash,
            emergency-contacts: emergency-contacts,
            registration-date: block-height,
            last-updated: block-height,
            is-active: true,
            insurance-provider: insurance-provider,
            primary-care-provider: primary-care-provider
          }
        )
        (var-set total-patients (+ (var-get total-patients) u1))
        (log-access tx-sender "registration" "Patient registered successfully")
        (ok true)
      )
    )
  )
)

;; Update patient information
(define-public (update-patient-info 
  (encrypted-data-hash (buff 32))
  (emergency-contacts (list 5 principal)))
  
  (match (map-get? patients { patient-id: tx-sender })
    patient-info
    (begin
      (map-set patients
        { patient-id: tx-sender }
        (merge patient-info {
          encrypted-data-hash: encrypted-data-hash,
          emergency-contacts: emergency-contacts,
          last-updated: block-height
        })
      )
      (log-access tx-sender "update" "Patient information updated")
      (ok true)
    )
    err-not-found
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - PROVIDER AUTHORIZATION
;; ===========================================

;; Authorize a healthcare provider
(define-public (authorize-provider 
  (provider-id principal)
  (can-read bool)
  (can-write bool)
  (can-emergency-access bool)
  (authorization-scope (string-ascii 50))
  (expiration-blocks (optional uint)))
  
  (if (is-none (map-get? patients { patient-id: tx-sender }))
    err-not-found
    (let ((expiration-date (match expiration-blocks
                            blocks (some (+ block-height blocks))
                            none)))
      (map-set provider-authorizations
        { patient-id: tx-sender, provider-id: provider-id }
        {
          can-read: can-read,
          can-write: can-write,
          can-emergency-access: can-emergency-access,
          authorized-date: block-height,
          expiration-date: expiration-date,
          authorization-scope: authorization-scope
        }
      )
      (log-access tx-sender "authorization" "Healthcare provider authorized")
      (ok true)
    )
  )
)

;; Revoke provider authorization
(define-public (revoke-provider-authorization (provider-id principal))
  (if (is-none (map-get? patients { patient-id: tx-sender }))
    err-not-found
    (if (is-none (map-get? provider-authorizations { patient-id: tx-sender, provider-id: provider-id }))
      err-not-found
      (begin
        (map-delete provider-authorizations { patient-id: tx-sender, provider-id: provider-id })
        (log-access tx-sender "revoke-auth" "Provider authorization revoked")
        (ok true)
      )
    )
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - MEDICAL RECORDS
;; ===========================================

;; Add medical record (by authorized provider)
(define-public (add-medical-record 
  (patient-id principal)
  (encrypted-data (buff 256))
  (record-type (string-ascii 20))
  (is-emergency bool))
  
  (let ((record-id (generate-record-id)))
    (if (and 
          (not is-emergency)
          (not (is-authorized-provider patient-id tx-sender "write")))
      err-unauthorized
      (if (is-none (map-get? patients { patient-id: patient-id }))
        err-not-found
        (begin
          (map-set medical-records
            { patient-id: patient-id, record-id: record-id }
            {
              encrypted-data: encrypted-data,
              record-type: record-type,
              created-by: tx-sender,
              created-date: block-height,
              record-hash: (sha256 encrypted-data),
              version: u1,
              is-emergency: is-emergency
            }
          )
          (var-set total-records (+ (var-get total-records) u1))
          (log-access patient-id "add-record" "Medical record added")
          (ok record-id)
        )
      )
    )
  )
)

;; Get medical record (by patient or authorized provider)
(define-public (get-medical-record (patient-id principal) (record-id (buff 32)))
  (if (and 
        (not (is-eq tx-sender patient-id))
        (not (is-authorized-provider patient-id tx-sender "read"))
        (not (var-get emergency-mode)))
    err-unauthorized
    (match (map-get? medical-records { patient-id: patient-id, record-id: record-id })
      record-info
      (begin
        (log-access patient-id "read-record" "Medical record accessed")
        (ok record-info)
      )
      err-not-found
    )
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - EMERGENCY ACCESS
;; ===========================================

;; Activate emergency access
(define-public (activate-emergency-access 
  (patient-id principal)
  (emergency-reason (string-ascii 100))
  (emergency-providers (list 10 principal)))
  
  ;; Only healthcare providers can activate emergency access
  (if (is-none (map-get? healthcare-providers { provider-id: tx-sender }))
    err-unauthorized
    (begin
      (map-set emergency-access
        { patient-id: patient-id }
        {
          is-emergency-active: true,
          activated-by: tx-sender,
          activation-time: block-height,
          emergency-providers: emergency-providers,
          emergency-reason: emergency-reason
        }
      )
      (log-access patient-id "emergency-access" "Emergency access activated")
      (ok true)
    )
  )
)

;; Deactivate emergency access
(define-public (deactivate-emergency-access (patient-id principal))
  (match (map-get? emergency-access { patient-id: patient-id })
    emergency-info
    (if (or 
          (is-eq tx-sender patient-id)
          (is-eq tx-sender (get activated-by emergency-info))
          (is-eq tx-sender contract-owner))
      (begin
        (map-delete emergency-access { patient-id: patient-id })
        (log-access patient-id "emergency-deactivate" "Emergency access deactivated")
        (ok true)
      )
      err-unauthorized
    )
    err-not-found
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - PROVIDER MANAGEMENT
;; ===========================================

;; Register healthcare provider
(define-public (register-healthcare-provider 
  (license-number (string-ascii 50))
  (specialization (string-ascii 50)))
  
  (if (is-some (map-get? healthcare-providers { provider-id: tx-sender }))
    err-already-exists
    (begin
      (map-set healthcare-providers
        { provider-id: tx-sender }
        {
          license-number: license-number,
          specialization: specialization,
          verification-status: false, ;; Requires admin verification
          reputation-score: u50, ;; Starting score
          total-patients: u0,
          registration-date: block-height
        }
      )
      (ok true)
    )
  )
)

;; ===========================================
;; READ-ONLY FUNCTIONS
;; ===========================================

;; Get patient information
(define-read-only (get-patient-info (patient-id principal))
  (map-get? patients { patient-id: patient-id })
)

;; Get provider authorization status
(define-read-only (get-provider-authorization (patient-id principal) (provider-id principal))
  (map-get? provider-authorizations { patient-id: patient-id, provider-id: provider-id })
)

;; Get emergency access status
(define-read-only (get-emergency-access-status (patient-id principal))
  (map-get? emergency-access { patient-id: patient-id })
)

;; Get provider information
(define-read-only (get-provider-info (provider-id principal))
  (map-get? healthcare-providers { provider-id: provider-id })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-patients: (var-get total-patients),
    total-records: (var-get total-records),
    contract-paused: (var-get contract-paused),
    emergency-mode: (var-get emergency-mode)
  }
)

;; ===========================================
;; ADMIN FUNCTIONS
;; ===========================================

;; Pause contract (emergency)
(define-public (pause-contract)
  (if (is-eq tx-sender contract-owner)
    (begin
      (var-set contract-paused true)
      (ok true)
    )
    err-owner-only
  )
)

;; Resume contract
(define-public (resume-contract)
  (if (is-eq tx-sender contract-owner)
    (begin
      (var-set contract-paused false)
      (ok true)
    )
    err-owner-only
  )
)

;; Verify healthcare provider
(define-public (verify-healthcare-provider (provider-id principal))
  (if (is-eq tx-sender contract-owner)
    (match (map-get? healthcare-providers { provider-id: provider-id })
      provider-info
      (begin
        (map-set healthcare-providers
          { provider-id: provider-id }
          (merge provider-info { verification-status: true })
        )
        (ok true)
      )
      err-not-found
    )
    err-owner-only
  )
)


;; title: patient-records-system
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

