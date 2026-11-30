import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../firebase/firebase_login.dart';
import '../../models/enums.dart';

/// "¿No tienes cuenta? Regístrate" con correo verificado por Firebase:
///
/// 1. Crea la cuenta de correo en Firebase y Firebase manda un enlace.
/// 2. Muestra [ConfirmarEnlaceScreen] hasta que el usuario abre el enlace.
/// 3. Completa el registro en PaPedir (`POST /auth/firebase` con `registro`:
///    nombre, teléfono, términos y, en la App Tienda, los datos del negocio).
///
/// Devuelve null si la sesión quedó iniciada (la app cambia sola de
/// pantalla), '' si el usuario se salió, o el mensaje de error.
Future<String?> registrarConCorreoVerificado(
  BuildContext context,
  FirebaseLogin firebase, {
  required AppTipo app,
  required String email,
  required String password,
  required Map<String, dynamic> registro,
}) async {
  var r = await firebase.crearCuentaCorreo(email, password);

  // Ya había una cuenta de Firebase con ese correo (por ejemplo, un registro
  // que se quedó sin verificar): se intenta entrar con la misma contraseña.
  if (r is ErrorFirebase && r.codigo == 'email-already-in-use') {
    r = await firebase.conCorreo(email, password, app);
    if (r is ErrorFirebase) {
      return 'Ese correo ya tiene una cuenta. Inicia sesión o recupera tu '
          'contraseña.';
    }
  }

  switch (r) {
    case ErrorFirebase(:final mensaje):
      return mensaje;
    case LoginCancelado():
      return '';
    case SesionIniciada():
      return null;
    case RegistroRequerido():
      final fin = await firebase.completarRegistro(app, registro);
      return fin is ErrorFirebase ? fin.mensaje : null;
    case CorreoSinVerificar(:final email):
      if (!context.mounted) return '';
      final listo = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => ConfirmarEnlaceScreen(
            email: email,
            app: app,
            registro: registro,
          ),
        ),
      );
      return listo == true ? null : '';
  }
}

// ───────────────────────── Estado ─────────────────────────

class _EnlaceState {
  const _EnlaceState({
    this.revisando = false,
    this.reenviando = false,
    this.segundos = 60,
    this.error,
    this.aviso,
    this.verificado = false,
  });

  final bool revisando;
  final bool reenviando;
  final int segundos;
  final String? error;
  final String? aviso;
  final bool verificado;

  _EnlaceState copyWith({
    bool? revisando,
    bool? reenviando,
    int? segundos,
    String? error,
    String? aviso,
    bool limpiar = false,
    bool? verificado,
  }) => _EnlaceState(
    revisando: revisando ?? this.revisando,
    reenviando: reenviando ?? this.reenviando,
    segundos: segundos ?? this.segundos,
    error: limpiar ? null : (error ?? this.error),
    aviso: limpiar ? null : (aviso ?? this.aviso),
    verificado: verificado ?? this.verificado,
  );
}

class _EnlaceNotifier extends AutoDisposeNotifier<_EnlaceState> {
  Timer? _reloj;

  @override
  _EnlaceState build() {
    ref.onDispose(() => _reloj?.cancel());
    _arrancarReloj();
    return const _EnlaceState();
  }

  void _arrancarReloj() {
    _reloj?.cancel();
    _reloj = Timer.periodic(const Duration(seconds: 1), (t) {
      final s = state.segundos - 1;
      state = state.copyWith(segundos: s < 0 ? 0 : s);
      if (s <= 0) t.cancel();
    });
  }

  /// "Ya abrí el enlace": recarga en Firebase y, si ya está verificado,
  /// completa el registro en PaPedir. true si quedó la sesión iniciada.
  Future<bool> revisar(AppTipo app, Map<String, dynamic> registro) async {
    if (state.revisando) return false;
    state = state.copyWith(revisando: true, limpiar: true);
    final firebase = ref.read(firebaseLoginProvider);
    var r = await firebase.yaVerifique(app);
    if (r is RegistroRequerido) {
      r = await firebase.completarRegistro(app, registro);
    }
    switch (r) {
      case SesionIniciada():
        state = state.copyWith(revisando: false, verificado: true);
        return true;
      case CorreoSinVerificar():
        state = state.copyWith(
          revisando: false,
          error:
              'Todavía no aparece confirmado. Abre el enlace del correo '
              '(el más reciente) y vuelve a intentar.',
        );
      case ErrorFirebase(:final mensaje):
        state = state.copyWith(revisando: false, error: mensaje);
      default:
        state = state.copyWith(revisando: false);
    }
    return false;
  }

  Future<void> reenviar() async {
    if (state.segundos > 0 || state.reenviando) return;
    state = state.copyWith(reenviando: true, limpiar: true);
    try {
      await ref.read(firebaseLoginProvider).reenviarVerificacion();
      state = state.copyWith(
        reenviando: false,
        segundos: 60,
        aviso: 'Te mandamos otro enlace. Usa el más reciente.',
      );
      _arrancarReloj();
    } catch (_) {
      state = state.copyWith(
        reenviando: false,
        error: 'No se pudo mandar otro enlace. Espera un momento.',
      );
    }
  }
}

final _enlaceProvider =
    NotifierProvider.autoDispose<_EnlaceNotifier, _EnlaceState>(
      _EnlaceNotifier.new,
    );


// ───────────────────────── Colores ─────────────────────────

class _Colores {
  const _Colores._({
    required this.fondo,
    required this.tarjeta,
    required this.borde,
    required this.texto,
    required this.secundario,
    required this.icono,
    required this.boton,
    required this.textoBoton,
  });

  factory _Colores.de(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const _Colores._(
          fondo: Color(0xFF121212),
          tarjeta: Color(0xFF1E1E1E),
          borde: Color(0xFF2E2E2E),
          texto: Color(0xFFF2F2F2),
          secundario: Color(0xFF9A9A9A),
          icono: Color(0xFF6E6E6E),
          boton: Color(0xFFF2F2F2),
          textoBoton: Color(0xFF111111),
        )
      : const _Colores._(
          fondo: Color(0xFFF5F5F3),
          tarjeta: Colors.white,
          borde: Color(0xFFE3E3E1),
          texto: Color(0xFF1A1A1A),
          secundario: Color(0xFF777777),
          icono: Color(0xFFC2C2C2),
          boton: Color(0xFF151515),
          textoBoton: Colors.white,
        );

  final Color fondo;
  final Color tarjeta;
  final Color borde;
  final Color texto;
  final Color secundario;
  final Color icono;
  final Color boton;
  final Color textoBoton;
}

const _rojo = Color(0xFFC62828);
const _verde = Color(0xFF2E7D32);

// ───────────────────────── Pantalla ─────────────────────────

/// "Te mandamos un enlace": espera a que el usuario abra el enlace que manda
/// Firebase. Es la misma en las tres apps. Regresa true si quedó la sesión.
class ConfirmarEnlaceScreen extends ConsumerWidget {
  const ConfirmarEnlaceScreen({
    super.key,
    required this.email,
    required this.app,
    required this.registro,
  });

  final String email;
  final AppTipo app;
  final Map<String, dynamic> registro;

  Future<void> _revisar(BuildContext context, WidgetRef ref) async {
    final ok = await ref.read(_enlaceProvider.notifier).revisar(app, registro);
    if (!ok || !context.mounted) return;
    HapticFeedback.mediumImpact();
    // Deja ver "Correo confirmado" un momento.
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (context.mounted) Navigator.of(context).pop(true);
  }

  Future<void> _usarOtroCorreo(BuildContext context, WidgetRef ref) async {
    await ref.read(firebaseLoginProvider).descartarCuentaSinVerificar();
    if (context.mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(_enlaceProvider);
    final c = _Colores.de(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (salio, _) {
        if (!salio && !st.verificado) _usarOtroCorreo(context, ref);
      },
      child: Scaffold(
        backgroundColor: c.fondo,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 24, 24),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: st.verificado
                          ? null
                          : () => _usarOtroCorreo(context, ref),
                      style: TextButton.styleFrom(
                        foregroundColor: c.texto,
                        textStyle: const TextStyle(fontSize: 16),
                      ),
                      icon: const Icon(Icons.arrow_back, size: 22),
                      label: const Text('Usar otro correo'),
                    ),
                  ),
                  const SizedBox(height: 44),
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Center(
                      child: _TarjetaPara(
                        email: email,
                        verificado: st.verificado,
                        colores: c,
                      ),
                    ),
                  ),
                  const SizedBox(height: 56),
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          st.verificado
                              ? 'Correo confirmado.'
                              : 'Te mandamos un enlace.',
                          style: TextStyle(
                            fontSize: 30,
                            height: 1.15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            color: c.texto,
                          ),
                        ),
                        const SizedBox(height: 18),
                        if (st.verificado)
                          Text(
                            'Listo, estamos abriendo tu cuenta.',
                            style: TextStyle(fontSize: 16, color: c.secundario),
                          )
                        else ...[
                          _Paso(
                            numero: '1',
                            texto:
                                'Abre el correo de PaPedir en tu bandeja '
                                '(o en spam).',
                            colores: c,
                          ),
                          _Paso(
                            numero: '2',
                            texto: 'Toca el enlace para confirmar tu dirección.',
                            colores: c,
                          ),
                          _Paso(
                            numero: '3',
                            texto: 'Regresa aquí y toca el botón de abajo.',
                            colores: c,
                            ultimo: true,
                          ),
                        ],
                        const SizedBox(height: 16),
                        _Mensaje(error: st.error, aviso: st.aviso, colores: c),
                        const SizedBox(height: 20),
                        SizedBox(
                          height: 54,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: c.boton,
                              foregroundColor: c.textoBoton,
                              disabledBackgroundColor: c.boton.withValues(
                                alpha: 0.35,
                              ),
                              disabledForegroundColor: c.textoBoton,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              textStyle: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed: st.revisando || st.verificado
                                ? null
                                : () => _revisar(context, ref),
                            child: st.revisando
                                ? SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: c.textoBoton,
                                    ),
                                  )
                                : Text(
                                    st.verificado
                                        ? 'Entrando…'
                                        : 'Ya abrí el enlace',
                                  ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        if (!st.verificado)
                          _Reenviar(
                            segundos: st.segundos,
                            reenviando: st.reenviando,
                            colores: c,
                            alTocar: () =>
                                ref.read(_enlaceProvider.notifier).reenviar(),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tarjeta "PARA" con el correo al que se mandó el enlace.
class _TarjetaPara extends StatelessWidget {
  const _TarjetaPara({
    required this.email,
    required this.verificado,
    required this.colores,
  });

  final String email;
  final bool verificado;
  final _Colores colores;

  @override
  Widget build(BuildContext context) {
    final c = colores;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      constraints: const BoxConstraints(maxWidth: 300),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      decoration: BoxDecoration(
        color: c.tarjeta,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: verificado ? _verde : c.borde,
          width: verificado ? 1.6 : 1.2,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            verificado ? Icons.mark_email_read : Icons.mail,
            size: 32,
            color: verificado ? _verde : c.icono,
          ),
          const SizedBox(width: 18),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  verificado ? 'VERIFICADO' : 'PARA',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: verificado ? _verde : c.secundario,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, color: c.texto),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Paso numerado; una línea punteada lo une con el siguiente.
class _Paso extends StatelessWidget {
  const _Paso({
    required this.numero,
    required this.texto,
    required this.colores,
    this.ultimo = false,
  });

  final String numero;
  final String texto;
  final _Colores colores;
  final bool ultimo;

  @override
  Widget build(BuildContext context) {
    final c = colores;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                Container(
                  width: 27,
                  height: 27,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.tarjeta,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: c.borde, width: 1.4),
                  ),
                  child: Text(
                    numero,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: c.texto,
                    ),
                  ),
                ),
                if (!ultimo)
                  Expanded(
                    child: CustomPaint(
                      painter: _Punteada(c.icono),
                      child: const SizedBox(width: 2),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 1, bottom: ultimo ? 0 : 20),
              child: Text(
                texto,
                style: TextStyle(fontSize: 17, height: 1.35, color: c.texto),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Punteada extends CustomPainter {
  _Punteada(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.2;
    for (var y = 4.0; y < size.height; y += 6) {
      canvas.drawLine(
        Offset(size.width / 2, y),
        Offset(size.width / 2, math.min(y + 3, size.height)),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _Punteada old) => old.color != color;
}

class _Mensaje extends StatelessWidget {
  const _Mensaje({this.error, this.aviso, required this.colores});

  final String? error;
  final String? aviso;
  final _Colores colores;

  @override
  Widget build(BuildContext context) {
    final texto = error ?? aviso;
    if (texto == null) return const SizedBox.shrink();
    final color = error != null ? _rojo : colores.texto;
    return Container(
      padding: const EdgeInsets.only(left: 10),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Text(
        texto,
        style: TextStyle(fontSize: 14, height: 1.4, color: color),
      ),
    );
  }
}

class _Reenviar extends StatelessWidget {
  const _Reenviar({
    required this.segundos,
    required this.reenviando,
    required this.colores,
    required this.alTocar,
  });

  final int segundos;
  final bool reenviando;
  final _Colores colores;
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) {
    final c = colores;
    final mm = (segundos ~/ 60).toString();
    final ss = (segundos % 60).toString().padLeft(2, '0');
    final estilo = TextStyle(
      fontSize: 16,
      color: c.secundario,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    if (reenviando) {
      return Row(
        children: [
          Text('Mandando otro enlace… ', style: estilo),
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ],
      );
    }
    if (segundos > 0) {
      return Text('¿No te llegó? Pide otro en $mm:$ss', style: estilo);
    }
    return Row(
      children: [
        Text('¿No te llegó? ', style: estilo),
        GestureDetector(
          onTap: alTocar,
          child: Text(
            'Mandar otro enlace',
            style: TextStyle(
              fontSize: 16,
              color: c.texto,
              fontWeight: FontWeight.w700,
              decoration: TextDecoration.underline,
            ),
          ),
        ),
      ],
    );
  }
}
