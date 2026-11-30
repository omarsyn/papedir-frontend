import 'package:core/core.dart' show guardarPreferenciasRemotas;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Se reemplaza en main() con la instancia ya cargada.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError(
    'Falta sobreescribir sharedPreferencesProvider en main()',
  ),
);

/// Tema elegido (claro, oscuro o el del teléfono). Se guarda en el
/// dispositivo (para que siga igual al cerrar la app) y en Firestore
/// (`usuarios/{uid}.tema`, ACUERDOS §13) para sincronizar entre teléfonos.
class TemaNotifier extends Notifier<ThemeMode> {
  static const _clave = 'tema';

  @override
  ThemeMode build() {
    final guardado = ref.watch(sharedPreferencesProvider).getString(_clave);
    return ThemeMode.values.firstWhere(
      (m) => m.name == guardado,
      orElse: () => ThemeMode.system,
    );
  }

  Future<void> cambiar(ThemeMode modo, {bool remoto = true}) async {
    state = modo;
    await ref.read(sharedPreferencesProvider).setString(_clave, modo.name);
    if (remoto) await guardarPreferenciasRemotas({'tema': _aRemoto[modo]});
  }

  /// Valor que llegó de Firestore (otro teléfono): se aplica y se guarda
  /// en el dispositivo sin volver a mandarlo a Firestore.
  void aplicarRemoto(String? valor) {
    final modo = _deRemoto[valor];
    if (modo != null && modo != state) cambiar(modo, remoto: false);
  }

  static const _aRemoto = {
    ThemeMode.system: 'sistema',
    ThemeMode.light: 'claro',
    ThemeMode.dark: 'oscuro',
  };
  static const _deRemoto = {
    'sistema': ThemeMode.system,
    'claro': ThemeMode.light,
    'oscuro': ThemeMode.dark,
  };
}

final temaProvider = NotifierProvider<TemaNotifier, ThemeMode>(
  TemaNotifier.new,
);

String etiquetaTema(ThemeMode m) => switch (m) {
  ThemeMode.light => 'Claro',
  ThemeMode.dark => 'Oscuro',
  ThemeMode.system => 'Igual que el teléfono',
};

/// Diálogo para elegir el tema desde el perfil.
Future<void> elegirTema(BuildContext context, WidgetRef ref) async {
  final actual = ref.read(temaProvider);
  final modo = await showDialog<ThemeMode>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Tema'),
      children: [
        for (final m in ThemeMode.values)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, m),
            child: Row(
              children: [
                Icon(
                  m == actual
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                const SizedBox(width: 12),
                Text(etiquetaTema(m)),
              ],
            ),
          ),
      ],
    ),
  );
  if (modo != null) await ref.read(temaProvider.notifier).cambiar(modo);
}

/// Temas de Cloud Messaging de esta app (ACUERDOS §13): `novedades` (todas
/// las apps) y `repartidores` (avisos de lluvia, alta demanda...). Se envían
/// desde la consola de Firebase.
Future<void> suscribirTemasRepartidor() async {
  final fcm = FirebaseMessaging.instance;
  for (final t in const ['novedades', 'repartidores']) {
    try {
      await fcm.subscribeToTopic(t);
    } catch (_) {
      // Sin Google Play Services o sin red: se reintenta en el próximo login.
    }
  }
}
