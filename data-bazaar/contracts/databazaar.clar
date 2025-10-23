;; Data Bazaar - Decentralized Data Marketplace Contract
;; Buy and sell datasets with access control and revenue sharing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-already-purchased (err u104))
(define-constant err-dataset-inactive (err u105))
(define-constant err-insufficient-payment (err u106))
(define-constant err-invalid-license (err u107))

;; Data Variables
(define-data-var dataset-counter uint u0)
(define-data-var purchase-counter uint u0)
(define-data-var platform-fee-percentage uint u300) ;; 3%

;; Data Maps
(define-map datasets
    uint
    {
        provider: principal,
        title: (string-ascii 128),
        category: (string-ascii 64),
        price: uint,
        data-hash: (buff 32),
        created-at: uint,
        is-active: bool,
        total-sales: uint,
        total-revenue: uint,
        license-type: (string-ascii 32)
    }
)

(define-map dataset-metadata
    uint
    {
        description: (string-utf8 512),
        sample-uri: (optional (string-ascii 256)),
        file-size: uint,
        format: (string-ascii 32),
        update-frequency: (string-ascii 64)
    }
)

(define-map purchases
    uint
    {
        dataset-id: uint,
        buyer: principal,
        purchased-at: uint,
        price-paid: uint,
        access-granted: bool,
        access-expires: (optional uint)
    }
)

(define-map buyer-access
    {dataset-id: uint, buyer: principal}
    {
        has-access: bool,
        purchased-at: uint,
        expires-at: (optional uint)
    }
)

(define-map dataset-purchases
    uint
    (list 1000 uint)
)

(define-map buyer-datasets
    principal
    (list 200 uint)
)

(define-map provider-earnings
    principal
    uint
)

(define-map dataset-reviews
    {dataset-id: uint, reviewer: principal}
    {
        rating: uint,
        review-text: (optional (string-utf8 256)),
        reviewed-at: uint
    }
)

(define-map dataset-ratings
    uint
    {
        total-rating: uint,
        review-count: uint,
        average-rating: uint
    }
)

;; Read-Only Functions
(define-read-only (get-dataset (dataset-id uint))
    (map-get? datasets dataset-id)
)

(define-read-only (get-dataset-metadata (dataset-id uint))
    (map-get? dataset-metadata dataset-id)
)

(define-read-only (get-purchase (purchase-id uint))
    (map-get? purchases purchase-id)
)

(define-read-only (has-access (dataset-id uint) (buyer principal))
    (match (map-get? buyer-access {dataset-id: dataset-id, buyer: buyer})
        access-info 
            (if (get has-access access-info)
                (match (get expires-at access-info)
                    expiry (ok (<= stacks-block-height expiry))
                    (ok true)
                )
                (ok false)
            )
        (ok false)
    )
)

(define-read-only (get-dataset-purchases (dataset-id uint))
    (default-to (list) (map-get? dataset-purchases dataset-id))
)

(define-read-only (get-buyer-datasets (buyer principal))
    (default-to (list) (map-get? buyer-datasets buyer))
)

(define-read-only (get-provider-earnings (provider principal))
    (default-to u0 (map-get? provider-earnings provider))
)

(define-read-only (get-dataset-review (dataset-id uint) (reviewer principal))
    (map-get? dataset-reviews {dataset-id: dataset-id, reviewer: reviewer})
)

(define-read-only (get-dataset-rating (dataset-id uint))
    (map-get? dataset-ratings dataset-id)
)

(define-read-only (get-total-datasets)
    (var-get dataset-counter)
)

;; Private Functions
(define-private (add-purchase-to-dataset (dataset-id uint) (purchase-id uint))
    (let ((current-list (default-to (list) (map-get? dataset-purchases dataset-id))))
        (map-set dataset-purchases dataset-id 
            (unwrap-panic (as-max-len? (append current-list purchase-id) u1000))
        )
    )
)

(define-private (add-dataset-to-buyer (buyer principal) (dataset-id uint))
    (let ((current-list (default-to (list) (map-get? buyer-datasets buyer))))
        (if (is-none (index-of current-list dataset-id))
            (map-set buyer-datasets buyer 
                (unwrap-panic (as-max-len? (append current-list dataset-id) u200))
            )
            true
        )
    )
)

(define-private (calculate-platform-fee (amount uint))
    (/ (* amount (var-get platform-fee-percentage)) u10000)
)

;; Public Functions
(define-public (list-dataset
    (title (string-ascii 128))
    (category (string-ascii 64))
    (price uint)
    (data-hash (buff 32))
    (license-type (string-ascii 32))
    (description (string-utf8 512))
    (sample-uri (optional (string-ascii 256)))
    (file-size uint)
    (format (string-ascii 32))
    (update-frequency (string-ascii 64))
)
    (let ((dataset-id (+ (var-get dataset-counter) u1)))
        (asserts! (> price u0) err-invalid-amount)
        (asserts! (> (len title) u0) err-invalid-amount)
        (asserts! (> file-size u0) err-invalid-amount)
        
        (map-set datasets dataset-id {
            provider: tx-sender,
            title: title,
            category: category,
            price: price,
            data-hash: data-hash,
            created-at: stacks-block-height,
            is-active: true,
            total-sales: u0,
            total-revenue: u0,
            license-type: license-type
        })
        
        (map-set dataset-metadata dataset-id {
            description: description,
            sample-uri: sample-uri,
            file-size: file-size,
            format: format,
            update-frequency: update-frequency
        })
        
        (map-set dataset-ratings dataset-id {
            total-rating: u0,
            review-count: u0,
            average-rating: u0
        })
        
        (var-set dataset-counter dataset-id)
        (ok dataset-id)
    )
)

(define-public (purchase-dataset (dataset-id uint) (access-duration (optional uint)))
    (let (
        (dataset (unwrap! (get-dataset dataset-id) err-not-found))
        (purchase-id (+ (var-get purchase-counter) u1))
        (existing-access (map-get? buyer-access {dataset-id: dataset-id, buyer: tx-sender}))
        (platform-fee (calculate-platform-fee (get price dataset)))
        (provider-amount (- (get price dataset) platform-fee))
        (expires-at (match access-duration
            duration (some (+ stacks-block-height duration))
            none
        ))
    )
        (asserts! (get is-active dataset) err-dataset-inactive)
        (asserts! (is-none existing-access) err-already-purchased)
        
        (map-set purchases purchase-id {
            dataset-id: dataset-id,
            buyer: tx-sender,
            purchased-at: stacks-block-height,
            price-paid: (get price dataset),
            access-granted: true,
            access-expires: expires-at
        })
        
        (map-set buyer-access {dataset-id: dataset-id, buyer: tx-sender} {
            has-access: true,
            purchased-at: stacks-block-height,
            expires-at: expires-at
        })
        
        (map-set datasets dataset-id
            (merge dataset {
                total-sales: (+ (get total-sales dataset) u1),
                total-revenue: (+ (get total-revenue dataset) (get price dataset))
            })
        )
        
        (map-set provider-earnings (get provider dataset)
            (+ (get-provider-earnings (get provider dataset)) provider-amount)
        )
        
        (add-purchase-to-dataset dataset-id purchase-id)
        (add-dataset-to-buyer tx-sender dataset-id)
        (var-set purchase-counter purchase-id)
        
        (ok purchase-id)
    )
)

(define-public (update-dataset-price (dataset-id uint) (new-price uint))
    (let ((dataset (unwrap! (get-dataset dataset-id) err-not-found)))
        (asserts! (is-eq tx-sender (get provider dataset)) err-unauthorized)
        (asserts! (> new-price u0) err-invalid-amount)
        
        (map-set datasets dataset-id
            (merge dataset {price: new-price})
        )
        
        (ok true)
    )
)

(define-public (toggle-dataset-status (dataset-id uint))
    (let ((dataset (unwrap! (get-dataset dataset-id) err-not-found)))
        (asserts! (is-eq tx-sender (get provider dataset)) err-unauthorized)
        
        (map-set datasets dataset-id
            (merge dataset {is-active: (not (get is-active dataset))})
        )
        
        (ok true)
    )
)

(define-public (update-dataset-hash (dataset-id uint) (new-hash (buff 32)))
    (let ((dataset (unwrap! (get-dataset dataset-id) err-not-found)))
        (asserts! (is-eq tx-sender (get provider dataset)) err-unauthorized)
        
        (map-set datasets dataset-id
            (merge dataset {data-hash: new-hash})
        )
        
        (ok true)
    )
)

(define-public (submit-review 
    (dataset-id uint) 
    (rating uint) 
    (review-text (optional (string-utf8 256)))
)
    (let (
        (dataset (unwrap! (get-dataset dataset-id) err-not-found))
        (access-info (unwrap! (map-get? buyer-access {dataset-id: dataset-id, buyer: tx-sender}) err-unauthorized))
        (current-ratings (unwrap! (get-dataset-rating dataset-id) err-not-found))
    )
        (asserts! (get has-access access-info) err-unauthorized)
        (asserts! (and (>= rating u1) (<= rating u5)) err-invalid-amount)
        
        (map-set dataset-reviews {dataset-id: dataset-id, reviewer: tx-sender} {
            rating: rating,
            review-text: review-text,
            reviewed-at: stacks-block-height
        })
        
        (let (
            (new-review-count (+ (get review-count current-ratings) u1))
            (new-total-rating (+ (get total-rating current-ratings) rating))
            (new-average (/ new-total-rating new-review-count))
        )
            (map-set dataset-ratings dataset-id {
                total-rating: new-total-rating,
                review-count: new-review-count,
                average-rating: new-average
            })
        )
        
        (ok true)
    )
)

(define-public (revoke-access (dataset-id uint) (buyer principal))
    (let (
        (dataset (unwrap! (get-dataset dataset-id) err-not-found))
        (access-info (unwrap! (map-get? buyer-access {dataset-id: dataset-id, buyer: buyer}) err-not-found))
    )
        (asserts! (is-eq tx-sender (get provider dataset)) err-unauthorized)
        
        (map-set buyer-access {dataset-id: dataset-id, buyer: buyer}
            (merge access-info {has-access: false})
        )
        
        (ok true)
    )
)

(define-public (withdraw-earnings (amount uint))
    (let ((earnings (get-provider-earnings tx-sender)))
        (asserts! (>= earnings amount) err-insufficient-payment)
        (asserts! (> amount u0) err-invalid-amount)
        
        (map-set provider-earnings tx-sender (- earnings amount))
        
        (ok amount)
    )
)

(define-public (update-platform-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-fee u1000) err-invalid-amount) ;; Max 10%
        (var-set platform-fee-percentage new-fee)
        (ok true)
    )
)
