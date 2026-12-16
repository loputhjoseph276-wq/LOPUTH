import '../models/payment.dart';
import 'api_service.dart';

abstract class PaymentProviderAdapter {
  Future<PaymentRequest> request({
    required String chatId,
    required String recipientId,
    required int amountMinor,
  });
}

class StubPaymentAdapter implements PaymentProviderAdapter {
  StubPaymentAdapter(this._api, this.provider);

  final ApiService _api;
  final String provider;

  @override
  Future<PaymentRequest> request({
    required String chatId,
    required String recipientId,
    required int amountMinor,
  }) async {
    final json = await _api.requestPayment(
      chatId: chatId,
      recipientId: recipientId,
      provider: provider,
      amountMinor: amountMinor,
    );
    return PaymentRequest.fromJson(json);
  }
}
