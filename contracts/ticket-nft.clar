;; title: ticket-nft
;; version: 1.0.0
;; summary: NFT-based ticket system for events
;; description: Generates and manages NFT tickets for events with comprehensive metadata and transfer controls

;; traits
;;

;; token definitions
(define-non-fungible-token ticket-nft uint)

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-ALREADY-EXISTS (err u409))
(define-constant ERR-INVALID-PRICE (err u400))
(define-constant ERR-TICKET-USED (err u410))
(define-constant ERR-EVENT-NOT-FOUND (err u405))
(define-constant ERR-INVALID-EVENT (err u406))
(define-constant ERR-SOLD-OUT (err u407))
(define-constant ERR-INSUFFICIENT-FUNDS (err u408))

;; data vars
(define-data-var last-token-id uint u0)
(define-data-var contract-uri (optional (string-utf8 256)) none)

;; data maps
(define-map token-metadata uint {
  event-id: uint,
  event-name: (string-utf8 100),
  event-date: uint,
  venue: (string-utf8 100),
  seat-number: (optional (string-utf8 20)),
  ticket-type: (string-utf8 50),
  purchase-price: uint,
  purchase-date: uint,
  is-used: bool
})

(define-map token-uris uint (string-utf8 256))
(define-map event-info uint {
  organizer: principal,
  name: (string-utf8 100),
  description: (string-utf8 500),
  venue: (string-utf8 100),
  date: uint,
  capacity: uint,
  ticket-price: uint,
  tickets-sold: uint,
  is-active: bool
})

(define-map authorized-minters principal bool)
(define-map event-organizers uint principal)

;; public functions

;; SIP-009 NFT functions
(define-public (transfer (token-id uint) (sender principal) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (nft-get-owner? ticket-nft token-id)) ERR-NOT-FOUND)
    (nft-transfer? ticket-nft token-id sender recipient)
  )
)

(define-read-only (get-owner (token-id uint))
  (ok (nft-get-owner? ticket-nft token-id))
)

(define-read-only (get-last-token-id)
  (ok (var-get last-token-id))
)

(define-read-only (get-token-uri (token-id uint))
  (ok (map-get? token-uris token-id))
)

;; Event management functions
(define-public (create-event 
  (event-name (string-utf8 100))
  (description (string-utf8 500))
  (venue (string-utf8 100))
  (date uint)
  (capacity uint)
  (ticket-price uint)
)
  (let (
    (event-id (+ (var-get last-token-id) u1))
  )
    (asserts! (> capacity u0) ERR-INVALID-EVENT)
    (asserts! (> ticket-price u0) ERR-INVALID-PRICE)
    (asserts! (> date burn-block-height) ERR-INVALID-EVENT)
    
    (map-set event-info event-id {
      organizer: tx-sender,
      name: event-name,
      description: description,
      venue: venue,
      date: date,
      capacity: capacity,
      ticket-price: ticket-price,
      tickets-sold: u0,
      is-active: true
    })
    
    (map-set event-organizers event-id tx-sender)
    (ok event-id)
  )
)

;; Ticket purchasing function
(define-public (purchase-ticket (event-id uint) (seat-number (optional (string-utf8 20))))
  (let (
    (event-data (unwrap! (map-get? event-info event-id) ERR-EVENT-NOT-FOUND))
    (token-id (+ (var-get last-token-id) u1))
    (ticket-price (get ticket-price event-data))
    (tickets-sold (get tickets-sold event-data))
    (capacity (get capacity event-data))
  )
    (asserts! (get is-active event-data) ERR-INVALID-EVENT)
    (asserts! (< tickets-sold capacity) ERR-SOLD-OUT)
    (asserts! (>= (stx-get-balance tx-sender) ticket-price) ERR-INSUFFICIENT-FUNDS)
    
    ;; Transfer STX payment to event organizer
    (try! (stx-transfer? ticket-price tx-sender (get organizer event-data)))
    
    ;; Mint NFT ticket
    (try! (nft-mint? ticket-nft token-id tx-sender))
    
    ;; Set ticket metadata
    (map-set token-metadata token-id {
      event-id: event-id,
      event-name: (get name event-data),
      event-date: (get date event-data),
      venue: (get venue event-data),
      seat-number: seat-number,
      ticket-type: u"general",
      purchase-price: ticket-price,
      purchase-date: burn-block-height,
      is-used: false
    })
    
    ;; Update tickets sold count
    (map-set event-info event-id 
      (merge event-data { tickets-sold: (+ tickets-sold u1) })
    )
    
    (var-set last-token-id token-id)
    (ok token-id)
  )
)

;; Ticket validation function for event entry
(define-public (validate-ticket (token-id uint))
  (let (
    (ticket-data (unwrap! (map-get? token-metadata token-id) ERR-NOT-FOUND))
    (owner (unwrap! (nft-get-owner? ticket-nft token-id) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-used ticket-data)) ERR-TICKET-USED)
    
    ;; Mark ticket as used
    (map-set token-metadata token-id
      (merge ticket-data { is-used: true })
    )
    
    (ok true)
  )
)

;; Event organizer functions
(define-public (update-event-status (event-id uint) (is-active bool))
  (let (
    (event-data (unwrap! (map-get? event-info event-id) ERR-EVENT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get organizer event-data)) ERR-NOT-AUTHORIZED)
    
    (map-set event-info event-id
      (merge event-data { is-active: is-active })
    )
    (ok true)
  )
)

(define-public (update-ticket-price (event-id uint) (new-price uint))
  (let (
    (event-data (unwrap! (map-get? event-info event-id) ERR-EVENT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get organizer event-data)) ERR-NOT-AUTHORIZED)
    (asserts! (> new-price u0) ERR-INVALID-PRICE)
    
    (map-set event-info event-id
      (merge event-data { ticket-price: new-price })
    )
    (ok true)
  )
)

;; Administrative functions
(define-public (set-contract-uri (uri (string-utf8 256)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set contract-uri (some uri))
    (ok true)
  )
)

(define-public (set-token-uri (token-id uint) (uri (string-utf8 256)))
  (let (
    (token-data (unwrap! (map-get? token-metadata token-id) ERR-NOT-FOUND))
    (event-data (unwrap! (map-get? event-info (get event-id token-data)) ERR-EVENT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get organizer event-data)) ERR-NOT-AUTHORIZED)
    (map-set token-uris token-id uri)
    (ok true)
  )
)

;; read only functions

(define-read-only (get-token-metadata (token-id uint))
  (map-get? token-metadata token-id)
)

(define-read-only (get-event-info (event-id uint))
  (map-get? event-info event-id)
)

(define-read-only (get-contract-uri)
  (var-get contract-uri)
)

(define-read-only (is-ticket-used (token-id uint))
  (match (map-get? token-metadata token-id)
    ticket-data (some (get is-used ticket-data))
    none
  )
)

(define-read-only (get-ticket-event-id (token-id uint))
  (match (map-get? token-metadata token-id)
    ticket-data (some (get event-id ticket-data))
    none
  )
)

(define-read-only (get-event-tickets-sold (event-id uint))
  (match (map-get? event-info event-id)
    event-data (some (get tickets-sold event-data))
    none
  )
)

(define-read-only (get-event-capacity (event-id uint))
  (match (map-get? event-info event-id)
    event-data (some (get capacity event-data))
    none
  )
)

(define-read-only (is-event-sold-out (event-id uint))
  (match (map-get? event-info event-id)
    event-data (>= (get tickets-sold event-data) (get capacity event-data))
    false
  )
)

;; private functions

(define-private (is-authorized-minter (sender principal))
  (default-to false (map-get? authorized-minters sender))
)

