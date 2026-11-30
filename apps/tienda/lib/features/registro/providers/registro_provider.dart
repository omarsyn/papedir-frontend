import 'package:core/core.dart'
    show
        AppTipo,
        ErrorFirebase,
        SesionIniciada,
        Tokens,
        authProvider,
        dioProvider,
        firebaseLoginProvider,
        registrarConCorreoVerificado,
        tokenStorageProvider;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api_error.dart';
import '../../../core/models.dart';

/// Controladores y llave del formulario de registro (se liberan solos).
class RegistroControllers {
  final form = GlobalKey<FormState>();
  final nombre = TextEditingController();
  final email = TextEditingController();
  final telefono = TextEditingController();
  final password = TextEditingController();
  final negocio = TextEditingController();
  final direccion = TextEditingController();

  void dispose() {
    nombre.dispose();
    email.dispose();
    telefono.dispose();
    password.dispose();
    negocio.dispose();
    direccion.dispose();
  }
}

final registroControllersProvider = Provider.autoDispose<RegistroControllers>((
  ref,
) {
  final c = RegistroControllers();
  ref.onDispose(c.dispose);
  return c;
});

class RegistroState {
  const RegistroState({
    this.categoria = 'comida',
    this.ubicacion,
    this.acepto = false,
    this.cargando = false,
    this.error,
    this.detalles = const {},
  });

  final String categoria;
  final Coordenadas? ubicacion;
  final bool acepto;
  final bool cargando;
  final String? error;
  final Map<String, String> detalles;

  RegistroState copyWith({
    String? categoria,
    Coordenadas? ubicacion,
    bool? acepto,
    bool? cargando,
    String? error,
    Map<String, String>? detalles,
    bool limpiarError = false,
  }) => RegistroState(
    categoria: categoria ?? this.categoria,
    ubicacion: ubicacion ?? this.ubicacion,
    acepto: acepto ?? this.acepto,
    cargando: cargando ?? this.cargando,
    error: limpiarError ? null : (error ?? this.error),
    detalles: detalles ?? this.detalles,
  );
}

class RegistroNotifier extends AutoDisposeNotifier<RegistroState> {
  @override
  RegistroState build() => const RegistroState();

  void cambiarCategoria(String c) {
    state = state.copyWith(categoria: c);
  }

  void fijarUbicacion(Coordenadas u) {
    state = state.copyWith(ubicacion: u, limpiarError: true);
  }

  void cambiarAcepto(bool v) {
    state = state.copyWith(acepto: v, limpiarError: true);
  }

  /// Devuelve true si la cuenta se creó y la sesión quedó iniciada.
  Future<bool> registrar({
    required String nombre,
    required String email,
    required String telefono,
    required String password,
    required String negocio,
    required String direccion,
    bool firebase = false,
    BuildContext? contexto,
  }) async {
    final ubicacion = state.ubicacion;
    if (ubicacion == null) {
      state = state.copyWith(
        error: 'Marca la ubicación de tu negocio en el mapa',
      );
      return false;
    }
    if (!state.acepto) {
      state = state.copyWith(
        error: 'Debes aceptar el aviso de privacidad y los términos',
      );
      return false;
    }
    state = state.copyWith(
      cargando: true,
      detalles: const {},
      limpiarError: true,
    );
    final datosTienda = {
      'nombre': negocio,
      'categoria': state.categoria,
      'direccion': direccion,
      'ubicacion': ubicacion.toJson(),
    };
    if (firebase) {
      // "Completa tu registro" de Google/GitHub/correo de Firebase.
      final r = await ref
          .read(firebaseLoginProvider)
          .completarRegistro(AppTipo.tienda, {
            if (nombre.isNotEmpty) 'nombre': nombre,
            'telefono': telefono,
            'aceptoTerminos': true,
            'tienda': datosTienda,
          });
      if (r is ErrorFirebase) {
        state = state.copyWith(cargando: false, error: r.mensaje);
        return false;
      }
      state = state.copyWith(cargando: false);
      return r is SesionIniciada;
    }
    // "Regístrate" con correo verificado: Firebase manda un enlace y, al
    // abrirlo, se registra la tienda en PaPedir.
    if (contexto != null) {
      final error = await registrarConCorreoVerificado(
        contexto,
        ref.read(firebaseLoginProvider),
        app: AppTipo.tienda,
        email: email,
        password: password,
        registro: {
          'nombre': nombre,
          'telefono': telefono,
          'aceptoTerminos': true,
          'tienda': datosTienda,
        },
      );
      // Con sesión la app pasa a "cuenta en revisión".
      if (!contexto.mounted) return error == null;
      state = state.copyWith(
        cargando: false,
        error: (error ?? '').isEmpty ? null : error,
      );
      return error == null;
    }
    try {
      final r = await conApiError(
        () => ref
            .read(dioProvider)
            .post<Map<String, dynamic>>(
              '/auth/register',
              data: {
                'nombre': nombre,
                'email': email,
                'password': password,
                'telefono': telefono,
                'rol': 'tienda',
                'aceptoTerminos': true,
                'tienda': datosTienda,
              },
            ),
      );
      await ref.read(tokenStorageProvider).saveTokens(Tokens.fromJson(r.data!));
      state = state.copyWith(cargando: false);
    } on ApiError catch (e) {
      state = state.copyWith(
        cargando: false,
        error: e.detalles.isEmpty ? e.message : 'Revisa los campos marcados',
        detalles: e.detalles,
      );
      return false;
    }
    // Va al final: al iniciar sesión la app cambia a "cuenta en revisión".
    await ref.read(authProvider.notifier).checkSession();
    return true;
  }
}

final registroProvider =
    NotifierProvider.autoDispose<RegistroNotifier, RegistroState>(
      RegistroNotifier.new,
    );
