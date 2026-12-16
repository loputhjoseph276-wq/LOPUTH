import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'services/auth_service.dart';
import 'services/api_service.dart';
import 'services/notification_service.dart';
import 'services/storage_service.dart';
import 'services/sync_service.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final storage = await StorageService.init();
  final notifications = NotificationService();
  await notifications.initialize();
  final auth = AuthService(storage, api: ApiService(baseUrl: AppState.apiUrl));
  final sync = SyncService(storage, auth, wsUrl: AppState.wsUrl);
  final appState = AppState(
    storage: storage,
    auth: auth,
    sync: sync,
    notifications: notifications,
  );
  await appState.init();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: appState),
        ChangeNotifierProvider.value(value: auth),
        Provider.value(value: sync),
      ],
      child: const LoputhApp(),
    ),
  );
}
