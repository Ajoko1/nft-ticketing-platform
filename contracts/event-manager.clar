;; title: event-manager
;; version: 1.0.0
;; summary: Event management contract for NFT ticketing platform
;; description: Handles event creation, ticket pricing, availability management, and event organizer operations

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-ALREADY-EXISTS (err u409))
(define-constant ERR-INVALID-PARAMETERS (err u400))
(define-constant ERR-EVENT-INACTIVE (err u405))
(define-constant ERR-EVENT-PAST (err u406))
(define-constant ERR-INSUFFICIENT-FUNDS (err u407))
(define-constant ERR-REFUND-NOT-ALLOWED (err u408))
(define-constant ERR-INVALID-DATE (err u410))

;; data vars
(define-data-var last-event-id uint u0)
(define-data-var platform-fee-percentage uint u250) ;; 2.5% in basis points
(define-data-var minimum-event-duration uint u86400) ;; 24 hours in seconds

;; data maps
(define-map events uint {
  organizer: principal,
  name: (string-utf8 100),
  description: (string-utf8 500),
  venue: (string-utf8 100),
  event-date: uint,
  created-date: uint,
  capacity: uint,
  base-price: uint,
  current-price: uint,
  tickets-sold: uint,
  revenue: uint,
  is-active: bool,
  is-cancelled: bool,
  refund-deadline: uint,
  category: (string-utf8 50)
})

(define-map event-settings uint {
  max-tickets-per-user: uint,
  sale-start-time: uint,
  sale-end-time: uint,
  transfer-enabled: bool,
  resale-enabled: bool,
  max-resale-price: uint
})

(define-map authorized-organizers principal bool)
(define-map user-ticket-counts { event-id: uint, user: principal } uint)
(define-map event-revenues uint uint)
(define-map platform-fees uint uint)

;; Revenue sharing maps
(define-map organizer-balances principal uint)
(define-map platform-balance uint uint)

;; Event categories and pricing tiers
(define-map pricing-tiers uint {
  tier-name: (string-utf8 50),
  price: uint,
  available-tickets: uint,
  sold-tickets: uint
})

;; public functions

;; Event creation function
(define-public (create-event 
  (name (string-utf8 100))
  (description (string-utf8 500))
  (venue (string-utf8 100))
  (event-date uint)
  (capacity uint)
  (base-price uint)
  (category (string-utf8 50))
)
  (let (
    (event-id (+ (var-get last-event-id) u1))
    (current-time burn-block-height)
    (refund-deadline (- event-date (var-get minimum-event-duration)))
  )
    ;; Validation checks
    (asserts! (> capacity u0) ERR-INVALID-PARAMETERS)
    (asserts! (> base-price u0) ERR-INVALID-PARAMETERS)
    (asserts! (> event-date (+ current-time (var-get minimum-event-duration))) ERR-INVALID-DATE)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMETERS)
    (asserts! (> (len venue) u0) ERR-INVALID-PARAMETERS)
    
    ;; Create event record
    (map-set events event-id {
      organizer: tx-sender,
      name: name,
      description: description,
      venue: venue,
      event-date: event-date,
      created-date: current-time,
      capacity: capacity,
      base-price: base-price,
      current-price: base-price,
      tickets-sold: u0,
      revenue: u0,
      is-active: true,
      is-cancelled: false,
      refund-deadline: refund-deadline,
      category: category
    })
    
    ;; Set default event settings
    (map-set event-settings event-id {
      max-tickets-per-user: u10,
      sale-start-time: current-time,
      sale-end-time: event-date,
      transfer-enabled: true,
      resale-enabled: true,
      max-resale-price: (* base-price u2)
    })
    
    ;; Initialize revenue tracking
    (map-set event-revenues event-id u0)
    (map-set platform-fees event-id u0)
    
    (var-set last-event-id event-id)
    (ok event-id)
  )
)

;; Ticket purchase function with advanced validation
(define-public (purchase-tickets (event-id uint) (quantity uint))
  (let (
    (event-data (unwrap! (map-get? events event-id) ERR-NOT-FOUND))
    (settings (unwrap! (map-get? event-settings event-id) ERR-NOT-FOUND))
    (current-user-count (default-to u0 (map-get? user-ticket-counts { event-id: event-id, user: tx-sender })))
    (total-cost (* (get current-price event-data) quantity))
    (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u10000))
    (organizer-revenue (- total-cost platform-fee))
  )
    ;; Validation checks
    (asserts! (get is-active event-data) ERR-EVENT-INACTIVE)
    (asserts! (not (get is-cancelled event-data)) ERR-EVENT-INACTIVE)
    (asserts! (> quantity u0) ERR-INVALID-PARAMETERS)
    (asserts! (<= (+ (get tickets-sold event-data) quantity) (get capacity event-data)) ERR-INVALID-PARAMETERS)
    (asserts! (<= (+ current-user-count quantity) (get max-tickets-per-user settings)) ERR-INVALID-PARAMETERS)
    (asserts! (>= burn-block-height (get sale-start-time settings)) ERR-INVALID-PARAMETERS)
    (asserts! (<= burn-block-height (get sale-end-time settings)) ERR-INVALID-PARAMETERS)
    (asserts! (>= (stx-get-balance tx-sender) total-cost) ERR-INSUFFICIENT-FUNDS)
    
    ;; Process payment
    (try! (stx-transfer? organizer-revenue tx-sender (get organizer event-data)))
    (try! (stx-transfer? platform-fee tx-sender CONTRACT-OWNER))
    
    ;; Update event data
    (map-set events event-id
      (merge event-data {
        tickets-sold: (+ (get tickets-sold event-data) quantity),
        revenue: (+ (get revenue event-data) organizer-revenue)
      })
    )
    
    ;; Update user ticket count
    (map-set user-ticket-counts 
      { event-id: event-id, user: tx-sender }
      (+ current-user-count quantity)
    )
    
    ;; Update revenue tracking
    (map-set event-revenues event-id 
      (+ (default-to u0 (map-get? event-revenues event-id)) organizer-revenue)
    )
    (map-set platform-fees event-id
      (+ (default-to u0 (map-get? platform-fees event-id)) platform-fee)
    )
    
    ;; Update organizer balance
    (map-set organizer-balances (get organizer event-data)
      (+ (default-to u0 (map-get? organizer-balances (get organizer event-data))) organizer-revenue)
    )
    
    (ok { tickets-purchased: quantity, total-cost: total-cost, event-id: event-id })
  )
)

;; Dynamic pricing function
(define-public (update-ticket-price (event-id uint) (new-price uint))
  (let (
    (event-data (unwrap! (map-get? events event-id) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get organizer event-data)) ERR-NOT-AUTHORIZED)
    (asserts! (get is-active event-data) ERR-EVENT-INACTIVE)
    (asserts! (> new-price u0) ERR-INVALID-PARAMETERS)
    
    (map-set events event-id
      (merge event-data { current-price: new-price })
    )
    (ok true)
  )
)

;; Event cancellation and refund function
(define-public (cancel-event (event-id uint))
  (let (
    (event-data (unwrap! (map-get? events event-id) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get organizer event-data)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-cancelled event-data)) ERR-EVENT-INACTIVE)
    
    (map-set events event-id
      (merge event-data {
        is-cancelled: true,
        is-active: false
      })
    )
    (ok true)
  )
)

;; Event settings management
(define-public (update-event-settings 
  (event-id uint)
  (max-tickets-per-user uint)
  (sale-start-time uint)
  (sale-end-time uint)
  (transfer-enabled bool)
  (resale-enabled bool)
)
  (let (
    (event-data (unwrap! (map-get? events event-id) ERR-NOT-FOUND))
    (current-settings (unwrap! (map-get? event-settings event-id) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get organizer event-data)) ERR-NOT-AUTHORIZED)
    (asserts! (< sale-start-time sale-end-time) ERR-INVALID-PARAMETERS)
    (asserts! (> max-tickets-per-user u0) ERR-INVALID-PARAMETERS)
    
    (map-set event-settings event-id {
      max-tickets-per-user: max-tickets-per-user,
      sale-start-time: sale-start-time,
      sale-end-time: sale-end-time,
      transfer-enabled: transfer-enabled,
      resale-enabled: resale-enabled,
      max-resale-price: (get max-resale-price current-settings)
    })
    (ok true)
  )
)

;; Revenue withdrawal function
(define-public (withdraw-revenue (event-id uint))
  (let (
    (event-data (unwrap! (map-get? events event-id) ERR-NOT-FOUND))
    (organizer-balance (default-to u0 (map-get? organizer-balances tx-sender)))
  )
    (asserts! (is-eq tx-sender (get organizer event-data)) ERR-NOT-AUTHORIZED)
    (asserts! (> organizer-balance u0) ERR-INSUFFICIENT-FUNDS)
    
    ;; Transfer revenue to organizer
    (try! (stx-transfer? organizer-balance CONTRACT-OWNER tx-sender))
    
    ;; Reset organizer balance
    (map-set organizer-balances tx-sender u0)
    
    (ok organizer-balance)
  )
)

;; Platform administration functions
(define-public (set-platform-fee (new-fee-percentage uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-fee-percentage u1000) ERR-INVALID-PARAMETERS) ;; Max 10%
    (var-set platform-fee-percentage new-fee-percentage)
    (ok true)
  )
)

(define-public (authorize-organizer (organizer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set authorized-organizers organizer true)
    (ok true)
  )
)

;; read only functions

(define-read-only (get-event (event-id uint))
  (map-get? events event-id)
)

(define-read-only (get-event-settings (event-id uint))
  (map-get? event-settings event-id)
)

(define-read-only (get-user-ticket-count (event-id uint) (user principal))
  (default-to u0 (map-get? user-ticket-counts { event-id: event-id, user: user }))
)

(define-read-only (get-event-revenue (event-id uint))
  (default-to u0 (map-get? event-revenues event-id))
)

(define-read-only (get-platform-fee (event-id uint))
  (default-to u0 (map-get? platform-fees event-id))
)

(define-read-only (get-organizer-balance (organizer principal))
  (default-to u0 (map-get? organizer-balances organizer))
)

(define-read-only (get-platform-fee-percentage)
  (var-get platform-fee-percentage)
)

(define-read-only (get-last-event-id)
  (var-get last-event-id)
)

(define-read-only (is-event-sold-out (event-id uint))
  (match (map-get? events event-id)
    event-data (>= (get tickets-sold event-data) (get capacity event-data))
    false
  )
)

(define-read-only (get-available-tickets (event-id uint))
  (match (map-get? events event-id)
    event-data (- (get capacity event-data) (get tickets-sold event-data))
    u0
  )
)

(define-read-only (is-sale-active (event-id uint))
  (match (map-get? event-settings event-id)
    settings (and 
      (>= burn-block-height (get sale-start-time settings))
      (<= burn-block-height (get sale-end-time settings))
    )
    false
  )
)

(define-read-only (calculate-ticket-cost (event-id uint) (quantity uint))
  (match (map-get? events event-id)
    event-data 
      (let (
        (total-cost (* (get current-price event-data) quantity))
        (platform-fee (/ (* total-cost (var-get platform-fee-percentage)) u10000))
      )
        (some {
          total-cost: total-cost,
          platform-fee: platform-fee,
          organizer-revenue: (- total-cost platform-fee)
        })
      )
    none
  )
)

;; private functions

(define-private (is-authorized-organizer (organizer principal))
  (default-to false (map-get? authorized-organizers organizer))
)

(define-private (calculate-dynamic-price (event-id uint))
  (match (map-get? events event-id)
    event-data
      (let (
        (sold-percentage (/ (* (get tickets-sold event-data) u100) (get capacity event-data)))
        (base-price (get base-price event-data))
      )
        ;; Simple dynamic pricing: increase price by 10% for every 25% sold
        (+ base-price (/ (* base-price sold-percentage) u250))
      )
    u0
  )
)

