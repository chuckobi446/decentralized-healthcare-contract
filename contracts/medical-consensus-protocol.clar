;; Decentralized Healthcare - Medical Consensus Protocol
;; A comprehensive smart contract for collaborative medical decision-making

;; ===========================================
;; CONSTANTS AND ERROR CODES
;; ===========================================

(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-already-exists (err u203))
(define-constant err-invalid-input (err u204))
(define-constant err-consensus-not-reached (err u205))
(define-constant err-case-closed (err u206))
(define-constant err-insufficient-reputation (err u207))
(define-constant err-voting-period-expired (err u208))
(define-constant err-already-voted (err u209))

;; Consensus thresholds
(define-constant min-consensus-threshold u3)
(define-constant max-consensus-threshold u10)
(define-constant min-reputation-score u30)
(define-constant voting-period-blocks u1440) ;; ~24 hours assuming 1 minute blocks

;; ===========================================
;; DATA STRUCTURES
;; ===========================================

;; Medical cases requiring consensus
(define-map medical-cases
  { case-id: (buff 32) }
  {
    patient-id: principal,
    case-description: (buff 256),
    submitted-by: principal,
    submission-date: uint,
    case-status: (string-ascii 20), ;; "open", "closed", "consensus-reached", "expired"
    consensus-threshold: uint,
    required-specializations: (list 5 (string-ascii 30)),
    urgency-level: uint, ;; 1-5 scale
    voting-deadline: uint,
    total-votes: uint,
    final-recommendation: (optional (buff 256))
  }
)

;; Provider votes on medical cases
(define-map case-votes
  { case-id: (buff 32), provider-id: principal }
  {
    vote-type: (string-ascii 20), ;; "approve", "reject", "abstain", "request-info"
    recommendation: (buff 256),
    confidence-level: uint, ;; 1-100
    vote-timestamp: uint,
    supporting-evidence: (list 3 (buff 64)),
    rationale: (buff 200)
  }
)

;; Consensus results for completed cases
(define-map consensus-results
  { case-id: (buff 32) }
  {
    total-participants: uint,
    approval-votes: uint,
    rejection-votes: uint,
    abstain-votes: uint,
    consensus-reached: bool,
    confidence-score: uint,
    final-decision: (string-ascii 20),
    decision-timestamp: uint,
    contributing-providers: (list 20 principal)
  }
)

;; Provider reputation and expertise tracking
(define-map provider-reputation
  { provider-id: principal }
  {
    total-cases-participated: uint,
    successful-predictions: uint,
    reputation-score: uint,
    specialization-areas: (list 5 (string-ascii 30)),
    peer-ratings: uint,
    last-activity: uint,
    expertise-level: (string-ascii 20) ;; "junior", "senior", "expert", "specialist"
  }
)

;; Case outcomes and follow-up tracking
(define-map case-outcomes
  { case-id: (buff 32) }
  {
    outcome-reported-by: principal,
    actual-outcome: (string-ascii 50),
    outcome-timestamp: uint,
    treatment-effectiveness: uint, ;; 1-100 scale
    patient-satisfaction: uint, ;; 1-100 scale
    complications: bool,
    follow-up-required: bool,
    outcome-description: (buff 256)
  }
)

;; Peer review and quality assurance
(define-map peer-reviews
  { review-id: (buff 32) }
  {
    case-id: (buff 32),
    reviewer-id: principal,
    reviewed-provider-id: principal,
    review-score: uint, ;; 1-100
    review-comments: (buff 200),
    review-timestamp: uint,
    review-category: (string-ascii 30), ;; "diagnosis", "treatment", "communication", "professionalism"
    improvement-suggestions: (buff 200)
  }
)

;; Treatment recommendations database
(define-map treatment-recommendations
  { recommendation-id: (buff 32) }
  {
    case-id: (buff 32),
    recommended-by: principal,
    treatment-type: (string-ascii 50),
    treatment-description: (buff 256),
    expected-outcomes: (buff 200),
    risk-factors: (buff 200),
    contraindications: (buff 200),
    estimated-duration: uint,
    estimated-cost: uint,
    evidence-level: (string-ascii 20) ;; "A", "B", "C", "D" based on evidence strength
  }
)

;; ===========================================
;; DATA VARIABLES
;; ===========================================

(define-data-var next-case-id uint u1)
(define-data-var next-review-id uint u1)
(define-data-var next-recommendation-id uint u1)
(define-data-var total-cases uint u0)
(define-data-var total-consensus-reached uint u0)
(define-data-var protocol-paused bool false)
(define-data-var min-providers-for-case uint u3)

;; ===========================================
;; PRIVATE FUNCTIONS
;; ===========================================

(define-private (generate-case-id)
  (let ((current-id (var-get next-case-id)))
    (var-set next-case-id (+ current-id u1))
    (sha256 (concat (unwrap-panic (to-consensus-buff? current-id)) 
                    (unwrap-panic (to-consensus-buff? block-height))
                    (unwrap-panic (to-consensus-buff? tx-sender))))
  )
)

(define-private (generate-review-id)
  (let ((current-id (var-get next-review-id)))
    (var-set next-review-id (+ current-id u1))
    (sha256 (concat (unwrap-panic (to-consensus-buff? current-id)) 
                    (unwrap-panic (to-consensus-buff? block-height))))
  )
)

(define-private (generate-recommendation-id)
  (let ((current-id (var-get next-recommendation-id)))
    (var-set next-recommendation-id (+ current-id u1))
    (sha256 (concat (unwrap-panic (to-consensus-buff? current-id)) 
                    (unwrap-panic (to-consensus-buff? block-height))))
  )
)

(define-private (calculate-consensus (case-id (buff 32)))
  (match (map-get? medical-cases { case-id: case-id })
    case-info
    (let (
      (threshold (get consensus-threshold case-info))
      (total-votes (get total-votes case-info))
    )
      (>= total-votes threshold)
    )
    false
  )
)

(define-private (is-voting-period-active (case-id (buff 32)))
  (match (map-get? medical-cases { case-id: case-id })
    case-info
    (< block-height (get voting-deadline case-info))
    false
  )
)

(define-private (has-provider-voted (case-id (buff 32)) (provider-id principal))
  (is-some (map-get? case-votes { case-id: case-id, provider-id: provider-id }))
)

(define-private (update-provider-reputation (provider-id principal) (performance-score uint))
  (match (map-get? provider-reputation { provider-id: provider-id })
    current-rep
    (let (
      (new-total-cases (+ (get total-cases-participated current-rep) u1))
      (new-successful (if (> performance-score u70) 
                        (+ (get successful-predictions current-rep) u1)
                        (get successful-predictions current-rep)))
      (new-reputation (/ (+ (* (get reputation-score current-rep) u9) performance-score) u10))
    )
      (map-set provider-reputation
        { provider-id: provider-id }
        (merge current-rep {
          total-cases-participated: new-total-cases,
          successful-predictions: new-successful,
          reputation-score: new-reputation,
          last-activity: block-height
        })
      )
    )
    ;; Initialize reputation if not found
    (map-set provider-reputation
      { provider-id: provider-id }
      {
        total-cases-participated: u1,
        successful-predictions: (if (> performance-score u70) u1 u0),
        reputation-score: performance-score,
        specialization-areas: (list),
        peer-ratings: u50,
        last-activity: block-height,
        expertise-level: "junior"
      }
    )
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - CASE MANAGEMENT
;; ===========================================

;; Submit a new medical case for consensus
(define-public (submit-medical-case
  (patient-id principal)
  (case-description (buff 256))
  (consensus-threshold uint)
  (required-specializations (list 5 (string-ascii 30)))
  (urgency-level uint))
  
  (if (var-get protocol-paused)
    err-unauthorized
    (if (or (< consensus-threshold min-consensus-threshold)
            (> consensus-threshold max-consensus-threshold))
      err-invalid-input
      (let (
        (case-id (generate-case-id))
        (voting-deadline (+ block-height 
                           (if (< urgency-level u3) 
                             voting-period-blocks 
                             (/ voting-period-blocks u2))))
      )
        (map-set medical-cases
          { case-id: case-id }
          {
            patient-id: patient-id,
            case-description: case-description,
            submitted-by: tx-sender,
            submission-date: block-height,
            case-status: "open",
            consensus-threshold: consensus-threshold,
            required-specializations: required-specializations,
            urgency-level: urgency-level,
            voting-deadline: voting-deadline,
            total-votes: u0,
            final-recommendation: none
          }
        )
        (var-set total-cases (+ (var-get total-cases) u1))
        (ok case-id)
      )
    )
  )
)

;; Vote on a medical case
(define-public (vote-on-case
  (case-id (buff 32))
  (vote-type (string-ascii 20))
  (recommendation (buff 256))
  (confidence-level uint)
  (supporting-evidence (list 3 (buff 64)))
  (rationale (buff 200)))
  
  (if (not (is-voting-period-active case-id))
    err-voting-period-expired
    (if (has-provider-voted case-id tx-sender)
      err-already-voted
      (match (map-get? provider-reputation { provider-id: tx-sender })
        rep-info
        (if (< (get reputation-score rep-info) min-reputation-score)
          err-insufficient-reputation
          (match (map-get? medical-cases { case-id: case-id })
            case-info
            (begin
              ;; Record the vote
              (map-set case-votes
                { case-id: case-id, provider-id: tx-sender }
                {
                  vote-type: vote-type,
                  recommendation: recommendation,
                  confidence-level: confidence-level,
                  vote-timestamp: block-height,
                  supporting-evidence: supporting-evidence,
                  rationale: rationale
                }
              )
              ;; Update case vote count
              (map-set medical-cases
                { case-id: case-id }
                (merge case-info { 
                  total-votes: (+ (get total-votes case-info) u1)
                })
              )
              ;; Check if consensus is reached
              (if (calculate-consensus case-id)
                (finalize-consensus case-id)
                (ok true)
              )
            )
            err-not-found
          )
        )
        err-insufficient-reputation
      )
    )
  )
)

;; Finalize consensus for a case
(define-private (finalize-consensus (case-id (buff 32)))
  (match (map-get? medical-cases { case-id: case-id })
    case-info
    (let (
      (approval-count u0) ;; This would be calculated by iterating through votes
      (rejection-count u0)
      (total-participants (get total-votes case-info))
    )
      ;; Update case status
      (map-set medical-cases
        { case-id: case-id }
        (merge case-info {
          case-status: "consensus-reached"
        })
      )
      ;; Record consensus result
      (map-set consensus-results
        { case-id: case-id }
        {
          total-participants: total-participants,
          approval-votes: approval-count,
          rejection-votes: rejection-count,
          abstain-votes: u0,
          consensus-reached: true,
          confidence-score: u85, ;; This would be calculated based on votes
          final-decision: "approved",
          decision-timestamp: block-height,
          contributing-providers: (list)
        }
      )
      (var-set total-consensus-reached (+ (var-get total-consensus-reached) u1))
      (ok true)
    )
    err-not-found
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - TREATMENT RECOMMENDATIONS
;; ===========================================

;; Add treatment recommendation
(define-public (add-treatment-recommendation
  (case-id (buff 32))
  (treatment-type (string-ascii 50))
  (treatment-description (buff 256))
  (expected-outcomes (buff 200))
  (risk-factors (buff 200))
  (contraindications (buff 200))
  (estimated-duration uint)
  (estimated-cost uint)
  (evidence-level (string-ascii 20)))
  
  (let ((recommendation-id (generate-recommendation-id)))
    (map-set treatment-recommendations
      { recommendation-id: recommendation-id }
      {
        case-id: case-id,
        recommended-by: tx-sender,
        treatment-type: treatment-type,
        treatment-description: treatment-description,
        expected-outcomes: expected-outcomes,
        risk-factors: risk-factors,
        contraindications: contraindications,
        estimated-duration: estimated-duration,
        estimated-cost: estimated-cost,
        evidence-level: evidence-level
      }
    )
    (ok recommendation-id)
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - PEER REVIEW
;; ===========================================

;; Submit peer review
(define-public (submit-peer-review
  (case-id (buff 32))
  (reviewed-provider-id principal)
  (review-score uint)
  (review-comments (buff 200))
  (review-category (string-ascii 30))
  (improvement-suggestions (buff 200)))
  
  (if (> review-score u100)
    err-invalid-input
    (let ((review-id (generate-review-id)))
      (map-set peer-reviews
        { review-id: review-id }
        {
          case-id: case-id,
          reviewer-id: tx-sender,
          reviewed-provider-id: reviewed-provider-id,
          review-score: review-score,
          review-comments: review-comments,
          review-timestamp: block-height,
          review-category: review-category,
          improvement-suggestions: improvement-suggestions
        }
      )
      ;; Update provider reputation based on peer review
      (update-provider-reputation reviewed-provider-id review-score)
      (ok review-id)
    )
  )
)

;; ===========================================
;; PUBLIC FUNCTIONS - OUTCOME TRACKING
;; ===========================================

;; Report case outcome
(define-public (report-case-outcome
  (case-id (buff 32))
  (actual-outcome (string-ascii 50))
  (treatment-effectiveness uint)
  (patient-satisfaction uint)
  (complications bool)
  (follow-up-required bool)
  (outcome-description (buff 256)))
  
  (map-set case-outcomes
    { case-id: case-id }
    {
      outcome-reported-by: tx-sender,
      actual-outcome: actual-outcome,
      outcome-timestamp: block-height,
      treatment-effectiveness: treatment-effectiveness,
      patient-satisfaction: patient-satisfaction,
      complications: complications,
      follow-up-required: follow-up-required,
      outcome-description: outcome-description
    }
  )
  ;; Update provider reputations based on outcome
  ;; This would involve complex logic to match predictions with outcomes
  (ok true)
)

;; ===========================================
;; READ-ONLY FUNCTIONS
;; ===========================================

;; Get medical case information
(define-read-only (get-medical-case (case-id (buff 32)))
  (map-get? medical-cases { case-id: case-id })
)

;; Get case vote information
(define-read-only (get-case-vote (case-id (buff 32)) (provider-id principal))
  (map-get? case-votes { case-id: case-id, provider-id: provider-id })
)

;; Get consensus results
(define-read-only (get-consensus-results (case-id (buff 32)))
  (map-get? consensus-results { case-id: case-id })
)

;; Get provider reputation
(define-read-only (get-provider-reputation (provider-id principal))
  (map-get? provider-reputation { provider-id: provider-id })
)

;; Get case outcome
(define-read-only (get-case-outcome (case-id (buff 32)))
  (map-get? case-outcomes { case-id: case-id })
)

;; Get treatment recommendation
(define-read-only (get-treatment-recommendation (recommendation-id (buff 32)))
  (map-get? treatment-recommendations { recommendation-id: recommendation-id })
)

;; Get peer review
(define-read-only (get-peer-review (review-id (buff 32)))
  (map-get? peer-reviews { review-id: review-id })
)

;; Get protocol statistics
(define-read-only (get-protocol-stats)
  {
    total-cases: (var-get total-cases),
    total-consensus-reached: (var-get total-consensus-reached),
    protocol-paused: (var-get protocol-paused),
    min-providers-for-case: (var-get min-providers-for-case)
  }
)

;; ===========================================
;; ADMIN FUNCTIONS
;; ===========================================

;; Pause protocol
(define-public (pause-protocol)
  (if (is-eq tx-sender contract-owner)
    (begin
      (var-set protocol-paused true)
      (ok true)
    )
    err-owner-only
  )
)

;; Resume protocol
(define-public (resume-protocol)
  (if (is-eq tx-sender contract-owner)
    (begin
      (var-set protocol-paused false)
      (ok true)
    )
    err-owner-only
  )
)

;; Update minimum providers required for case
(define-public (update-min-providers (new-min uint))
  (if (is-eq tx-sender contract-owner)
    (begin
      (var-set min-providers-for-case new-min)
      (ok true)
    )
    err-owner-only
  )
)


;; title: medical-consensus-protocol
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

