import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'state/scraper_state.dart';
import 'ui/home_screen.dart';

void main() {
  runApp(const MapsLeadKitApp());
}

class MapsLeadKitApp extends StatelessWidget {
  const MapsLeadKitApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => ScraperState(),
      child: MaterialApp(
        title: 'Maps Lead Kit',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        ),
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox(),
        ),
        home: const HomeScreen(),
      ),
    );
  }
}
