import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'app_state.dart';
import 'ui/connect_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = await AppState.create();
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: state),
        ChangeNotifierProvider.value(value: state.ros),
        ChangeNotifierProvider.value(value: state.pad),
        ChangeNotifierProvider.value(value: state.teleop),
      ],
      child: const PocketVizApp(),
    ),
  );
}

class PocketVizApp extends StatelessWidget {
  const PocketVizApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PocketViz',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF3A7BD5), brightness: Brightness.dark),
        useMaterial3: true,
      ),
      home: const ConnectScreen(),
    );
  }
}
