import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'services/auth_service.dart';
import 'screens/chats_screen.dart';
import 'screens/login_screen.dart';
import 'state/app_state.dart';

class LoputhApp extends StatelessWidget {
  const LoputhApp({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    return MaterialApp(
      title: 'LOPUTH',
      debugShowCheckedModeBanner: false,
      themeMode: appState.themeMode,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.indigo,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: Consumer<AuthService>(
        builder: (_, auth, __) =>
            auth.isAuthenticated ? const ChatsScreen() : const LoginScreen(),
      ),
    );
  }
}
