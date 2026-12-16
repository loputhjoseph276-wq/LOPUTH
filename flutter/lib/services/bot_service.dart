import '../models/bot.dart';
import 'api_service.dart';

class BotService {
  BotService(this._api);

  final ApiService _api;

  Future<BotAccount> createBot(String name) async {
    final json = await _api.createBot(name);
    return BotAccount.fromJson(json);
  }

  Future<void> webhook({
    required String token,
    required String chatId,
    required String eventType,
    required Map<String, dynamic> payload,
  }) => _api.botWebhook(
    token: token,
    chatId: chatId,
    eventType: eventType,
    payload: payload,
  );

  Future<void> button({
    required String botId,
    required String chatId,
    required String buttonId,
  }) => _api.botButton(botId: botId, chatId: chatId, buttonId: buttonId);
}
