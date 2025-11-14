;; Clinical Laboratory Hemolysis Rejection Tracking System
;; A quality assurance platform for documenting specimen rejections,
;; analyzing collection issues, and reducing patient redraws

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-severity (err u105))

;; Data Variables
(define-data-var rejection-counter uint u0)
(define-data-var collector-counter uint u0)
(define-data-var feedback-counter uint u0)
(define-data-var action-counter uint u0)
(define-data-var total-specimens-processed uint u0)

;; Data Maps

;; Rejection records with comprehensive metadata
(define-map rejections
  { rejection-id: uint }
  {
    specimen-id: uint,
    patient-id: (string-ascii 50),
    collection-timestamp: uint,
    rejection-timestamp: uint,
    lab-section: (string-ascii 50),
    hemolysis-severity: uint,  ;; 0=none, 1=slight, 2=moderate, 3=severe
    collector: principal,
    department: (string-ascii 50),
    notes: (string-ascii 200),
    reported-by: principal
  }
)

;; Collector profiles and performance tracking
(define-map collectors
  { collector-principal: principal }
  {
    collector-id: uint,
    name: (string-ascii 100),
    department: (string-ascii 50),
    registration-date: uint,
    total-specimens: uint,
    total-rejections: uint,
    active: bool
  }
)

;; Improvement actions and interventions
(define-map improvement-actions
  { action-id: uint }
  {
    description: (string-ascii 200),
    target-collector: (optional principal),
    target-department: (optional (string-ascii 50)),
    implementation-date: uint,
    created-by: principal,
    status: (string-ascii 20),  ;; planned, active, completed
    effectiveness-score: (optional uint)
  }
)

;; Feedback entries for collector education
(define-map feedback-entries
  { feedback-id: uint }
  {
    recipient: principal,
    issue-description: (string-ascii 200),
    recommendations: (string-ascii 300),
    created-date: uint,
    created-by: principal,
    reviewed: bool,
    review-date: (optional uint)
  }
)

;; Department statistics
(define-map department-stats
  { department: (string-ascii 50) }
  {
    total-specimens: uint,
    total-rejections: uint,
    last-updated: uint
  }
)

;; Authorized quality coordinators
(define-map quality-coordinators
  { coordinator: principal }
  { authorized: bool }
)

;; Read-only functions

(define-read-only (get-rejection (rejection-id uint))
  (map-get? rejections { rejection-id: rejection-id })
)

(define-read-only (get-collector (collector-principal principal))
  (map-get? collectors { collector-principal: collector-principal })
)

(define-read-only (get-collector-stats (collector-principal principal))
  (match (map-get? collectors { collector-principal: collector-principal })
    collector-data
      (let
        (
          (total (get total-specimens collector-data))
          (rejection-count (get total-rejections collector-data))
        )
        (ok {
          name: (get name collector-data),
          department: (get department collector-data),
          total-specimens: total,
          total-rejections: rejection-count,
          rejection-rate: (if (> total u0)
            (/ (* rejection-count u10000) total)  ;; Rate as basis points
            u0
          ),
          active: (get active collector-data)
        })
      )
    (err err-not-found)
  )
)

(define-read-only (get-department-stats (department (string-ascii 50)))
  (match (map-get? department-stats { department: department })
    stats
      (let
        (
          (total (get total-specimens stats))
          (rejection-count (get total-rejections stats))
        )
        (ok {
          department: department,
          total-specimens: total,
          total-rejections: rejection-count,
          rejection-rate: (if (> total u0)
            (/ (* rejection-count u10000) total)
            u0
          ),
          last-updated: (get last-updated stats)
        })
      )
    (err err-not-found)
  )
)

(define-read-only (get-feedback (feedback-id uint))
  (map-get? feedback-entries { feedback-id: feedback-id })
)

(define-read-only (get-improvement-action (action-id uint))
  (map-get? improvement-actions { action-id: action-id })
)

(define-read-only (get-overall-rejection-rate)
  (let
    (
      (total (var-get total-specimens-processed))
      (rejection-count (var-get rejection-counter))
    )
    (ok {
      total-specimens: total,
      total-rejections: rejection-count,
      rejection-rate: (if (> total u0)
        (/ (* rejection-count u10000) total)
        u0
      )
    })
  )
)

(define-read-only (is-quality-coordinator (coordinator principal))
  (default-to false
    (get authorized (map-get? quality-coordinators { coordinator: coordinator }))
  )
)

(define-read-only (get-rejection-counter)
  (ok (var-get rejection-counter))
)

(define-read-only (get-collector-counter)
  (ok (var-get collector-counter))
)

;; Public functions

;; Register a new collector in the system
(define-public (register-collector (name (string-ascii 100)) (department (string-ascii 50)))
  (let
    (
      (collector-id (+ (var-get collector-counter) u1))
      (current-time block-height)
    )
    (asserts! (is-none (map-get? collectors { collector-principal: tx-sender })) (err err-already-exists))
    (asserts! (> (len name) u0) (err err-invalid-input))
    (asserts! (> (len department) u0) (err err-invalid-input))
    
    (map-set collectors
      { collector-principal: tx-sender }
      {
        collector-id: collector-id,
        name: name,
        department: department,
        registration-date: current-time,
        total-specimens: u0,
        total-rejections: u0,
        active: true
      }
    )
    (var-set collector-counter collector-id)
    (ok collector-id)
  )
)

;; Record a hemolyzed specimen rejection
(define-public (record-rejection
  (specimen-id uint)
  (patient-id (string-ascii 50))
  (collection-timestamp uint)
  (lab-section (string-ascii 50))
  (hemolysis-severity uint)
  (collector principal)
  (department (string-ascii 50))
  (notes (string-ascii 200))
  )
  (let
    (
      (rejection-id (+ (var-get rejection-counter) u1))
      (current-time block-height)
    )
    ;; Validations
    (asserts! (or (is-eq tx-sender contract-owner) (is-quality-coordinator tx-sender)) (err err-unauthorized))
    (asserts! (<= hemolysis-severity u3) (err err-invalid-severity))
    (asserts! (> specimen-id u0) (err err-invalid-input))
    (asserts! (> (len patient-id) u0) (err err-invalid-input))
    (asserts! (is-some (map-get? collectors { collector-principal: collector })) (err err-not-found))
    
    ;; Record the rejection
    (map-set rejections
      { rejection-id: rejection-id }
      {
        specimen-id: specimen-id,
        patient-id: patient-id,
        collection-timestamp: collection-timestamp,
        rejection-timestamp: current-time,
        lab-section: lab-section,
        hemolysis-severity: hemolysis-severity,
        collector: collector,
        department: department,
        notes: notes,
        reported-by: tx-sender
      }
    )
    
    ;; Update counters
    (var-set rejection-counter rejection-id)
    
    ;; Update collector statistics
    (try! (update-collector-rejection-stats collector))
    
    ;; Update department statistics
    (unwrap! (update-department-stats department true) (err err-invalid-input))
    
    (ok rejection-id)
  )
)

;; Update collector specimen count (called when specimen is collected)
(define-public (record-specimen-collection (collector principal))
  (begin
    (asserts! (or (is-eq tx-sender contract-owner) (is-quality-coordinator tx-sender)) (err err-unauthorized))
    (asserts! (is-some (map-get? collectors { collector-principal: collector })) (err err-not-found))
    
    (match (map-get? collectors { collector-principal: collector })
      collector-data
        (begin
          (map-set collectors
            { collector-principal: collector }
            (merge collector-data {
              total-specimens: (+ (get total-specimens collector-data) u1)
            })
          )
          (var-set total-specimens-processed (+ (var-get total-specimens-processed) u1))
          
          ;; Update department stats
          (unwrap! (update-department-stats (get department collector-data) false) (err err-invalid-input))
          (ok true)
        )
      (err err-not-found)
    )
  )
)

;; Create an improvement action
(define-public (create-improvement-action
  (description (string-ascii 200))
  (target-collector (optional principal))
  (target-department (optional (string-ascii 50)))
  (status (string-ascii 20))
  )
  (let
    (
      (action-id (+ (var-get action-counter) u1))
      (current-time block-height)
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-quality-coordinator tx-sender)) (err err-unauthorized))
    (asserts! (> (len description) u0) (err err-invalid-input))
    
    (map-set improvement-actions
      { action-id: action-id }
      {
        description: description,
        target-collector: target-collector,
        target-department: target-department,
        implementation-date: current-time,
        created-by: tx-sender,
        status: status,
        effectiveness-score: none
      }
    )
    (var-set action-counter action-id)
    (ok action-id)
  )
)

;; Provide feedback to a collector
(define-public (provide-feedback
  (recipient principal)
  (issue-description (string-ascii 200))
  (recommendations (string-ascii 300))
  )
  (let
    (
      (feedback-id (+ (var-get feedback-counter) u1))
      (current-time block-height)
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-quality-coordinator tx-sender)) (err err-unauthorized))
    (asserts! (is-some (map-get? collectors { collector-principal: recipient })) (err err-not-found))
    (asserts! (> (len issue-description) u0) (err err-invalid-input))
    
    (map-set feedback-entries
      { feedback-id: feedback-id }
      {
        recipient: recipient,
        issue-description: issue-description,
        recommendations: recommendations,
        created-date: current-time,
        created-by: tx-sender,
        reviewed: false,
        review-date: none
      }
    )
    (var-set feedback-counter feedback-id)
    (ok feedback-id)
  )
)

;; Mark feedback as reviewed
(define-public (mark-feedback-reviewed (feedback-id uint))
  (let
    (
      (current-time block-height)
    )
    (match (map-get? feedback-entries { feedback-id: feedback-id })
      feedback-data
        (begin
          (asserts! (is-eq tx-sender (get recipient feedback-data)) (err err-unauthorized))
          (map-set feedback-entries
            { feedback-id: feedback-id }
            (merge feedback-data {
              reviewed: true,
              review-date: (some current-time)
            })
          )
          (ok true)
        )
      (err err-not-found)
    )
  )
)

;; Update improvement action status
(define-public (update-action-status
  (action-id uint)
  (new-status (string-ascii 20))
  (effectiveness-score (optional uint))
  )
  (begin
    (asserts! (or (is-eq tx-sender contract-owner) (is-quality-coordinator tx-sender)) (err err-unauthorized))
    (match (map-get? improvement-actions { action-id: action-id })
      action-data
        (begin
          (map-set improvement-actions
            { action-id: action-id }
            (merge action-data {
              status: new-status,
              effectiveness-score: effectiveness-score
            })
          )
          (ok true)
        )
      (err err-not-found)
    )
  )
)

;; Deactivate a collector
(define-public (deactivate-collector (collector principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) (err err-owner-only))
    (match (map-get? collectors { collector-principal: collector })
      collector-data
        (begin
          (map-set collectors
            { collector-principal: collector }
            (merge collector-data { active: false })
          )
          (ok true)
        )
      (err err-not-found)
    )
  )
)

;; Authorize a quality coordinator
(define-public (authorize-coordinator (coordinator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) (err err-owner-only))
    (map-set quality-coordinators
      { coordinator: coordinator }
      { authorized: true }
    )
    (ok true)
  )
)

;; Revoke coordinator authorization
(define-public (revoke-coordinator (coordinator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) (err err-owner-only))
    (map-set quality-coordinators
      { coordinator: coordinator }
      { authorized: false }
    )
    (ok true)
  )
)

;; Private functions

(define-private (update-collector-rejection-stats (collector principal))
  (match (map-get? collectors { collector-principal: collector })
    collector-data
      (begin
        (map-set collectors
          { collector-principal: collector }
          (merge collector-data {
            total-rejections: (+ (get total-rejections collector-data) u1)
          })
        )
        (ok true)
      )
    (err err-not-found)
  )
)

(define-private (update-department-stats (department (string-ascii 50)) (is-rejection bool))
  (let
    (
      (result (match (map-get? department-stats { department: department })
        stats
          ;; Update existing stats
          (map-set department-stats
            { department: department }
            {
              total-specimens: (if is-rejection
                (get total-specimens stats)
                (+ (get total-specimens stats) u1)
              ),
              total-rejections: (if is-rejection
                (+ (get total-rejections stats) u1)
                (get total-rejections stats)
              ),
              last-updated: block-height
            }
          )
        ;; Create new department stats entry
        (map-set department-stats
          { department: department }
          {
            total-specimens: (if is-rejection u0 u1),
            total-rejections: (if is-rejection u1 u0),
            last-updated: block-height
          }
        )
      ))
    )
    (ok result)
  )
)

;; Initialize contract owner as first quality coordinator
(map-set quality-coordinators
  { coordinator: contract-owner }
  { authorized: true }
)

