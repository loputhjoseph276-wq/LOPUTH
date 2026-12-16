class PaymentRequest {
  PaymentRequest({
    required this.id,
    required this.provider,
    required this.amountMinor,
    required this.currency,
    required this.status,
  });

  final String id;
  final String provider;
  final int amountMinor;
  final String currency;
  final String status;

  factory PaymentRequest.fromJson(Map<String, dynamic> json) => PaymentRequest(
    id: json['id'] as String,
    provider: json['provider'] as String,
    amountMinor: json['amountMinor'] as int? ?? 0,
    currency: json['currency'] as String? ?? 'UGX',
    status: json['status'] as String? ?? 'pending',
  );
}
