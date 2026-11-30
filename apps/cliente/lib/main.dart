import 'package:core/core.dart'
    show
        AppTipo,
        AuthState,
        LoginScreen,
        authProvider,
        dioProvider,
        preferenciasRemotasProvider,
        fcmServiceProvider,
        LocalNotificationsService;
import 'package:core/push/avisos.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/preferencias.dart';
import 'core/tema.dart';
import 'core/temas_fcm.dart';
import 'features/auth/screens/register_screen.dart';
import 'features/home/home_shell.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/pedidos/screens/pedido_detalle_screen.dart';
import 'features/recuperar/recuperar_screen.dart';
import 'features/terminos/terminos_pendientes_screen.dart';

/// Navegador de la app, para abrir un pedido al tocar una notificación.
/// Se crea uno nuevo cada vez que cambia la llave del MaterialApp (iniciar o
/// cerrar sesión): si se reusara, Flutter conservaría la navegación anterior.
var _navegador = GlobalKey<NavigatorState>();
String? _llaveNavegador;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp();
    // App en segundo plano o cerrada (Android muestra la notificación).
    FirebaseMessaging.onBackgroundMessage(avisoEnSegundoPlano);
    // App abierta: la notificación se muestra con flutter_local_notifications.
    await LocalNotificationsService.instance.inicializar(
      onTapNotificacion: (payload) => _abrirAviso(datosDeAviso(payload)),
    );
  } catch (_) {
    // Sin Firebase la app sigue funcionando; solo se pierden las notificaciones.
  }
  final prefs = await SharedPreferences.getInstance();
  runApp(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const PaPedirCliente(),
    ),
  );
}

/// Al tocar una notificación con `pedidoId` (pedido aceptado, en camino...)
/// se abre el detalle del pedido. Los avisos de la consola solo abren la app.
void _abrirAviso(Map<String, dynamic> datos) {
  final pedidoId = datos['pedidoId']?.toString();
  if (pedidoId == null || pedidoId.isEmpty) return;
  despuesDelCuadro(() {
    _navegador.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => PedidoDetalleScreen(pedidoId: pedidoId),
      ),
    );
  });
}

const _bienvenida = [
  PaginaOnboarding(
    icono: Icons.storefront,
    titulo: 'Tiendas de Celaya',
    texto: 'Pide comida, abarrotes o medicina de los negocios cerca de ti.',
  ),
  PaginaOnboarding(
    icono: Icons.map_outlined,
    titulo: 'Marca tu dirección',
    texto:
        'Elige el punto exacto en el mapa para que el repartidor llegue sin perderse.',
  ),
  PaginaOnboarding(
    icono: Icons.delivery_dining,
    titulo: 'Sigue tu pedido',
    texto: 'Ve en qué va tu pedido y recíbelo con tu código de entrega.',
  ),
];

/// Diseño de la app (ver core/tema.dart). El color de la marca no cambia.
ThemeData _tema(Brightness brillo) =>
    construirTema(const Color(0xFF1565C0), brillo);

/// Ajusta el cliente HTTP y recupera la sesión guardada (si existe).
final arranqueProvider = FutureProvider<void>((ref) async {
  await Future<void>.delayed(Duration.zero);
  final dio = ref.read(dioProvider);
  // Render (plan gratis) puede tardar hasta ~1 min en despertar.
  dio.options.connectTimeout = const Duration(seconds: 60);
  dio.options.receiveTimeout = const Duration(seconds: 60);
  await ref.read(authProvider.notifier).checkSession();
});

class PaPedirCliente extends ConsumerWidget {
  const PaPedirCliente({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Registra el token de notificaciones cada vez que se inicia sesión.
    ref.listen<AuthState>(authProvider, (previous, next) {
      if (previous?.usuario == null && next.usuario != null) {
        ref
            .read(fcmServiceProvider)
            .registerDevice(AppTipo.cliente)
            .catchError((Object _) {});
        // Temas de Cloud Messaging que se envían desde la consola de Firebase.
        suscribirTemas([
          'novedades',
          if (ref.read(promocionesProvider)) 'promociones',
        ]);
        // Listener global: primer plano, segundo plano y app cerrada.
        escucharAvisos(
          ref.read(fcmServiceProvider),
          alTocar: _abrirAviso,
        ).catchError((Object _) {});
      }
    });

    // Preferencias en Firestore: si cambian en otro teléfono, se aplican aquí.
    ref.listen<AsyncValue<Map<String, dynamic>?>>(
      preferenciasRemotasProvider,
      (_, siguiente) => aplicarPreferenciasRemotas(ref, siguiente.valueOrNull),
    );

    final arranque = ref.watch(arranqueProvider);
    final autenticado = ref.watch(authProvider).isAuthenticated;

    final onboardingVisto = ref.watch(onboardingVistoProvider);

    final Widget inicio;
    if (!onboardingVisto) {
      inicio = const OnboardingScreen(paginas: _bienvenida);
    } else if (arranque.isLoading) {
      inicio = const Scaffold(body: Center(child: CircularProgressIndicator()));
    } else if (!autenticado) {
      inicio = Builder(
        builder: (context) => LoginScreen(
          appTipo: AppTipo.cliente,
          logo: Image.asset('assets/logo.png', height: 110),
          tituloApp: 'PaPedir',
          onIrARegistro: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const RegisterScreen()),
            );
          },
          onOlvidePassword: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const RecuperarScreen(app: AppTipo.cliente),
              ),
            );
          },
        ),
      );
    } else if (ref.watch(authProvider).usuario?.terminosPendientes ?? false) {
      // Hay términos nuevos: se aceptan antes de entrar.
      inicio = const TerminosPendientesScreen();
    } else {
      inicio = const HomeShell();
    }

    final llave = '$autenticado|$onboardingVisto';
    if (llave != _llaveNavegador) {
      _llaveNavegador = llave;
      _navegador = GlobalKey<NavigatorState>();
    }

    return MaterialApp(
      // La llave reinicia la navegación al iniciar o cerrar sesión.
      key: ValueKey<String>(llave),
      navigatorKey: _navegador,
      title: 'PaPedir',
      debugShowCheckedModeBanner: false,
      theme: _tema(Brightness.light),
      darkTheme: _tema(Brightness.dark),
      themeMode: ref.watch(temaProvider),
      // Preferencia "Texto grande" (Firestore / teléfono).
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(
            ref.watch(fuenteGrandeProvider) ? 1.15 : 1.0,
          ),
        ),
        child: child!,
      ),
      home: inicio,
    );
  }
}
