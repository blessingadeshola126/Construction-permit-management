;; Construction Permit Management System
;; Streamlined building permit application and approval system

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u100))
(define-constant err-permit-not-found (err u101))
(define-constant err-invalid-status (err u102))
(define-constant err-inspection-not-found (err u103))
(define-constant err-permit-exists (err u104))
(define-constant err-already-approved (err u105))
(define-constant err-already-rejected (err u106))
(define-constant err-not-inspector (err u107))
(define-constant err-not-applicant (err u108))
(define-constant err-permit-expired (err u109))

;; Status codes
(define-constant status-pending u1)
(define-constant status-under-review u2)
(define-constant status-approved u3)
(define-constant status-rejected u4)
(define-constant status-issued u5)
(define-constant status-expired u6)

;; Inspection status
(define-constant inspection-scheduled u1)
(define-constant inspection-passed u2)
(define-constant inspection-failed u3)
(define-constant inspection-cancelled u4)

;; Data Variables
(define-data-var total-permits uint u0)
(define-data-var total-inspections uint u0)
(define-data-var total-approved-permits uint u0)

;; Data Maps
(define-map permit-applications
  { permit-id: uint }
  {
    applicant: principal,
    project-address: (string-ascii 200),
    project-type: (string-ascii 50),
    estimated-cost: uint,
    status: uint,
    applied-at: uint,
    reviewed-at: uint,
    reviewer: (optional principal),
    expiration: uint,
    notes: (string-ascii 500)
  }
)

(define-map inspections
  { inspection-id: uint }
  {
    permit-id: uint,
    inspector: principal,
    inspection-type: (string-ascii 50),
    scheduled-date: uint,
    completed-date: uint,
    status: uint,
    compliance-verified: bool,
    findings: (string-ascii 500)
  }
)

(define-map permit-inspections
  { permit-id: uint }
  { inspection-ids: (list 10 uint) }
)

(define-map inspectors
  { inspector: principal }
  { active: bool, certifications: (string-ascii 200) }
)

(define-map compliance-records
  { permit-id: uint }
  {
    code-compliance: bool,
    safety-compliance: bool,
    environmental-compliance: bool,
    verified-by: principal,
    verified-at: uint
  }
)

;; Private Functions
(define-private (is-permit-owner (permit-id uint) (caller principal))
  (match (map-get? permit-applications { permit-id: permit-id })
    permit-data (is-eq (get applicant permit-data) caller)
    false
  )
)

(define-private (is-inspector (caller principal))
  (match (map-get? inspectors { inspector: caller })
    inspector-data (get active inspector-data)
    false
  )
)

;; Read-only Functions
(define-read-only (get-permit (permit-id uint))
  (map-get? permit-applications { permit-id: permit-id })
)

(define-read-only (get-inspection (inspection-id uint))
  (map-get? inspections { inspection-id: inspection-id })
)

(define-read-only (get-permit-inspections (permit-id uint))
  (map-get? permit-inspections { permit-id: permit-id })
)

(define-read-only (get-compliance-record (permit-id uint))
  (map-get? compliance-records { permit-id: permit-id })
)

(define-read-only (get-inspector-info (inspector principal))
  (map-get? inspectors { inspector: inspector })
)

(define-read-only (get-total-permits)
  (var-get total-permits)
)

(define-read-only (get-total-inspections)
  (var-get total-inspections)
)

(define-read-only (get-total-approved-permits)
  (var-get total-approved-permits)
)

(define-read-only (is-permit-expired (permit-id uint))
  (match (map-get? permit-applications { permit-id: permit-id })
    permit-data (> block-height (get expiration permit-data))
    true
  )
)

;; Public Functions
(define-public (submit-permit-application
    (permit-id uint)
    (project-address (string-ascii 200))
    (project-type (string-ascii 50))
    (estimated-cost uint)
    (notes (string-ascii 500))
  )
  (begin
    (asserts! (is-none (map-get? permit-applications { permit-id: permit-id })) err-permit-exists)
    (map-set permit-applications
      { permit-id: permit-id }
      {
        applicant: tx-sender,
        project-address: project-address,
        project-type: project-type,
        estimated-cost: estimated-cost,
        status: status-pending,
        applied-at: block-height,
        reviewed-at: u0,
        reviewer: none,
        expiration: (+ block-height u52560), ;; ~1 year in blocks
        notes: notes
      }
    )
    (var-set total-permits (+ (var-get total-permits) u1))
    (ok permit-id)
  )
)

(define-public (review-application (permit-id uint) (approve bool) (review-notes (string-ascii 500)))
  (let
    (
      (permit (unwrap! (map-get? permit-applications { permit-id: permit-id }) err-permit-not-found))
    )
    (asserts! (is-eq (get status permit) status-pending) err-invalid-status)
    (map-set permit-applications
      { permit-id: permit-id }
      (merge permit {
        status: (if approve status-approved status-rejected),
        reviewed-at: block-height,
        reviewer: (some tx-sender),
        notes: review-notes
      })
    )
    (if approve
      (var-set total-approved-permits (+ (var-get total-approved-permits) u1))
      true
    )
    (ok approve)
  )
)

(define-public (register-inspector (inspector principal) (certifications (string-ascii 200)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (map-set inspectors
      { inspector: inspector }
      { active: true, certifications: certifications }
    )
    (ok true)
  )
)

(define-public (deactivate-inspector (inspector principal))
  (let
    (
      (inspector-data (unwrap! (map-get? inspectors { inspector: inspector }) err-not-inspector))
    )
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (map-set inspectors
      { inspector: inspector }
      (merge inspector-data { active: false })
    )
    (ok true)
  )
)

(define-public (schedule-inspection
    (permit-id uint)
    (inspection-type (string-ascii 50))
    (scheduled-date uint)
  )
  (let
    (
      (permit (unwrap! (map-get? permit-applications { permit-id: permit-id }) err-permit-not-found))
      (inspection-id (var-get total-inspections))
      (current-inspections (default-to
        { inspection-ids: (list) }
        (map-get? permit-inspections { permit-id: permit-id })
      ))
    )
    (asserts! (is-inspector tx-sender) err-not-inspector)
    (asserts! (is-eq (get status permit) status-approved) err-invalid-status)
    (map-set inspections
      { inspection-id: inspection-id }
      {
        permit-id: permit-id,
        inspector: tx-sender,
        inspection-type: inspection-type,
        scheduled-date: scheduled-date,
        completed-date: u0,
        status: inspection-scheduled,
        compliance-verified: false,
        findings: ""
      }
    )
    (map-set permit-inspections
      { permit-id: permit-id }
      { inspection-ids: (unwrap-panic (as-max-len? (append (get inspection-ids current-inspections) inspection-id) u10)) }
    )
    (var-set total-inspections (+ inspection-id u1))
    (ok inspection-id)
  )
)

(define-public (complete-inspection
    (inspection-id uint)
    (passed bool)
    (findings (string-ascii 500))
  )
  (let
    (
      (inspection (unwrap! (map-get? inspections { inspection-id: inspection-id }) err-inspection-not-found))
    )
    (asserts! (is-eq tx-sender (get inspector inspection)) err-not-authorized)
    (asserts! (is-eq (get status inspection) inspection-scheduled) err-invalid-status)
    (map-set inspections
      { inspection-id: inspection-id }
      (merge inspection {
        completed-date: block-height,
        status: (if passed inspection-passed inspection-failed),
        compliance-verified: passed,
        findings: findings
      })
    )
    (ok passed)
  )
)

(define-public (verify-compliance
    (permit-id uint)
    (code-compliance bool)
    (safety-compliance bool)
    (environmental-compliance bool)
  )
  (let
    (
      (permit (unwrap! (map-get? permit-applications { permit-id: permit-id }) err-permit-not-found))
    )
    (asserts! (is-inspector tx-sender) err-not-inspector)
    (map-set compliance-records
      { permit-id: permit-id }
      {
        code-compliance: code-compliance,
        safety-compliance: safety-compliance,
        environmental-compliance: environmental-compliance,
        verified-by: tx-sender,
        verified-at: block-height
      }
    )
    (ok true)
  )
)

(define-public (issue-permit (permit-id uint))
  (let
    (
      (permit (unwrap! (map-get? permit-applications { permit-id: permit-id }) err-permit-not-found))
      (compliance (map-get? compliance-records { permit-id: permit-id }))
    )
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (asserts! (is-eq (get status permit) status-approved) err-invalid-status)
    (asserts! (is-some compliance) err-not-authorized)
    (map-set permit-applications
      { permit-id: permit-id }
      (merge permit { status: status-issued })
    )
    (ok true)
  )
)

(define-public (update-permit-status (permit-id uint) (new-status uint))
  (let
    (
      (permit (unwrap! (map-get? permit-applications { permit-id: permit-id }) err-permit-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-not-authorized)
    (map-set permit-applications
      { permit-id: permit-id }
      (merge permit { status: new-status })
    )
    (ok true)
  )
)

(define-public (cancel-inspection (inspection-id uint))
  (let
    (
      (inspection (unwrap! (map-get? inspections { inspection-id: inspection-id }) err-inspection-not-found))
    )
    (asserts! (or
      (is-eq tx-sender (get inspector inspection))
      (is-eq tx-sender contract-owner)
    ) err-not-authorized)
    (asserts! (is-eq (get status inspection) inspection-scheduled) err-invalid-status)
    (map-set inspections
      { inspection-id: inspection-id }
      (merge inspection { status: inspection-cancelled })
    )
    (ok true)
  )
)


;; title: permit-coordinator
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

