import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/api_client.dart';
import '../../firebase/firebase_login.dart';
import '../../models/enums.dart';
import '../auth_provider.dart';
import 'completar_registro_screen.dart';

/// Ocultar o mostrar la contraseña (sin setState).
final _ocultarPasswordProvider = StateProvider.autoDispose<bool>((_) => true);

/// true mientras se entra con Google, GitHub o correo de Firebase.
final _firebaseOcupadoProvider = StateProvider.autoDispose<bool>((_) => false);

/// Mensaje de error de Firebase (además del de /auth/login).
final _errorFirebaseProvider = StateProvider.autoDispose<String?>((_) => null);

/// false: pantalla de bienvenida con los botones; true: formulario de correo.
final _conCorreoProvider = StateProvider.autoDispose<bool>((_) => false);

/// Ligas de términos y privacidad (GET /legal). Si falla, se usan las de
/// la página web.
final _ligasLegalesProvider = FutureProvider.autoDispose<(String, String)>((
  ref,
) async {
  const web = 'https://papedir-frontend.vercel.app';
  try {
    final r = await ref.read(dioProvider).get<Map<String, dynamic>>('/legal');
    final d = r.data ?? const {};
    return (
      '${d['terminosUrl'] ?? '$web/terminos'}',
      '${d['avisoPrivacidadUrl'] ?? '$web/privacidad'}',
    );
  } catch (_) {
    return ('$web/terminos', '$web/privacidad');
  }
});

const _radio = 6.0;
const _altoBoton = 54.0;

/// Pantalla de inicio de sesión de las 3 apps.
///
/// - Bienvenida: ilustración, Google, GitHub y "Continuar con correo".
/// - Correo y contraseña: primero `/auth/login` (cuentas de PaPedir y de
///   prueba); si la cuenta es de Firebase (`CUENTA_FIREBASE`), entra con
///   Firebase Authentication.
/// - Google y GitHub: Firebase Authentication → `POST /auth/firebase`.
/// - La primera vez con Firebase se pide "Completa tu registro".
class LoginScreen extends ConsumerStatefulWidget {
  final AppTipo appTipo;
  final String tituloApp;
  final VoidCallback? onIrARegistro;

  /// Abre la pantalla de recuperar contraseña de la app (opcional).
  final VoidCallback? onOlvidePassword;
  final Widget? logo;

  /// Frase grande de bienvenida. Si es null se usa la de cada app.
  final String? frase;

  /// Texto bajo la frase. Si es null se usa el de cada app.
  final String? subtitulo;

  /// Pantalla propia para "Completa tu registro" (la App Tienda pide los
  /// datos de la tienda). Si es null se usa [CompletarRegistroScreen].
  final Future<void> Function(BuildContext context, RegistroRequerido datos)?
  onRegistroFirebase;

  const LoginScreen({
    super.key,
    required this.appTipo,
    required this.tituloApp,
    this.onIrARegistro,
    this.onOlvidePassword,
    this.logo,
    this.frase,
    this.subtitulo,
    this.onRegistroFirebase,
  });

  /// Frase y subtítulo de bienvenida según la app.
  (String, String) get _textos => switch (appTipo) {
    AppTipo.tienda => (
      'Recibe pedidos y haz crecer tu negocio.',
      'Administra tus pedidos, tu menú y tus ventas desde un solo lugar.',
    ),
    AppTipo.repartidor => (
      'Entrega pedidos y gana a tu ritmo.',
      'Tú eliges cuándo conectarte y cobras por cada entrega.',
    ),
    AppTipo.cliente || AppTipo.web => (
      'Pide lo que quieras, cuando quieras.',
      'La forma más rápida y confiable de recibir tus compras.',
    ),
  };

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

// Solo guarda los controladores de texto; el estado va en providers.
class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  FirebaseLogin get _firebase => ref.read(firebaseLoginProvider);

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    ref.read(_errorFirebaseProvider.notifier).state = null;
    final ok = await ref
        .read(authProvider.notifier)
        .login(
          email: _emailCtrl.text,
          password: _passwordCtrl.text,
          app: widget.appTipo,
        );
    if (ok || !mounted) return;
    // La cuenta se creó con Firebase: se entra por ahí.
    if (ref.read(authProvider).errorCode == 'CUENTA_FIREBASE') {
      await _conFirebase(
        () => _firebase.conCorreo(
          _emailCtrl.text,
          _passwordCtrl.text,
          widget.appTipo,
        ),
      );
    }
  }

  Future<void> _conFirebase(Future<ResultadoFirebase> Function() accion) async {
    final ocupado = ref.read(_firebaseOcupadoProvider.notifier);
    ocupado.state = true;
    ref.read(_errorFirebaseProvider.notifier).state = null;
    try {
      await _manejar(await accion());
    } finally {
      if (mounted) ocupado.state = false;
    }
  }

  Future<void> _manejar(ResultadoFirebase r) async {
    if (!mounted) return;
    switch (r) {
      case SesionIniciada():
      case LoginCancelado():
        return; // con sesión, la app cambia sola de pantalla
      case ErrorFirebase(:final mensaje):
        ref.read(_errorFirebaseProvider.notifier).state = mensaje;
      case RegistroRequerido():
        if (widget.onRegistroFirebase != null) {
          await widget.onRegistroFirebase!(context, r);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  CompletarRegistroScreen(app: widget.appTipo, datos: r),
            ),
          );
        }
      case CorreoSinVerificar(:final email):
        await _revisaTuCorreo(email);
    }
  }

  Future<void> _revisaTuCorreo(String email) async {
    final accion = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.mark_email_unread_outlined, size: 40),
        title: const Text('Revisa tu correo'),
        content: Text(
          'Te enviamos un enlace para verificar $email. Ábrelo y después '
          'toca "Ya lo verifiqué". Revisa también la carpeta de spam.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'reenviar'),
            child: const Text('Reenviar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'listo'),
            child: const Text('Ya lo verifiqué'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (accion == 'reenviar') {
      await _firebase.reenviarVerificacion();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Te enviamos otro correo')));
      await _revisaTuCorreo(email);
    } else if (accion == 'listo') {
      await _conFirebase(() => _firebase.yaVerifique(widget.appTipo));
    }
  }

  void _cambiarModo(bool conCorreo) {
    ref.read(_errorFirebaseProvider.notifier).state = null;
    ref.read(_conCorreoProvider.notifier).state = conCorreo;
    if (!conCorreo) FocusScope.of(context).unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final firebaseOcupado = ref.watch(_firebaseOcupadoProvider);
    final errorFirebase = ref.watch(_errorFirebaseProvider);
    final conCorreo = ref.watch(_conCorreoProvider);
    final ocupado = authState.isLoading || firebaseOcupado;
    // CUENTA_FIREBASE no es un error para el usuario: se reintenta solo.
    final error =
        errorFirebase ??
        (authState.errorCode == 'CUENTA_FIREBASE'
            ? null
            : authState.errorMessage);
    final tema = Theme.of(context);
    final esquema = tema.colorScheme;

    return PopScope(
      // En el formulario de correo, "atrás" regresa a la bienvenida.
      canPop: !conCorreo,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cambiarModo(false);
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                // Un solo Form: el formulario de correo vive dentro.
                child: Form(
                  key: _formKey,
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.logo != null) ...[
                      Center(child: widget.logo!),
                      const SizedBox(height: 10),
                    ],
                    Text(
                      widget.tituloApp,
                      textAlign: TextAlign.center,
                      style: tema.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Inicia sesión para continuar',
                      textAlign: TextAlign.center,
                      style: tema.textTheme.bodyLarge?.copyWith(
                        color: esquema.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 20),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: conCorreo
                          ? _formulario(context, ocupado)
                          : _bienvenida(context, ocupado),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 14),
                      _CajaError(texto: error),
                    ],
                    if (!conCorreo) ...[
                      const SizedBox(height: 22),
                      const _TextoLegalLogin(),
                    ],
                  ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bienvenida(BuildContext context, bool ocupado) {
    final tema = Theme.of(context);
    final esquema = tema.colorScheme;
    return Column(
      key: const ValueKey('bienvenida'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240),
          child: Image.asset(
            'assets/login/login_ilustracion.png',
            package: 'core',
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
        const SizedBox(height: 22),
        Text(
          widget.frase ?? widget._textos.$1,
          textAlign: TextAlign.center,
          style: tema.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          widget.subtitulo ?? widget._textos.$2,
          textAlign: TextAlign.center,
          style: tema.textTheme.bodyLarge?.copyWith(
            color: esquema.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        // Línea de carga sin mover el resto de la pantalla.
        SizedBox(
          height: 3,
          child: ocupado
              ? LinearProgressIndicator(
                  borderRadius: BorderRadius.circular(2),
                )
              : null,
        ),
        const SizedBox(height: 12),
        _BotonLogin(
          texto: 'Continuar con Google',
          relleno: true,
          icono: Image.asset(
            'assets/login/google.png',
            package: 'core',
            width: 24,
            height: 24,
            errorBuilder: (_, _, _) =>
                const Icon(Icons.g_mobiledata_rounded, size: 30),
          ),
          onPressed: ocupado
              ? null
              : () => _conFirebase(
                  () => _firebase.conProveedor(
                    ProveedorFirebase.google,
                    widget.appTipo,
                  ),
                ),
        ),
        const SizedBox(height: 12),
        _BotonLogin(
          texto: 'Continuar con GitHub',
          icono: Image.asset(
            'assets/login/github.png',
            package: 'core',
            width: 24,
            height: 24,
            color: esquema.onSurface,
            errorBuilder: (_, _, _) => const Icon(Icons.code_rounded),
          ),
          onPressed: ocupado
              ? null
              : () => _conFirebase(
                  () => _firebase.conProveedor(
                    ProveedorFirebase.github,
                    widget.appTipo,
                  ),
                ),
        ),
        const SizedBox(height: 12),
        _BotonLogin(
          texto: 'Continuar con tu correo',
          onPressed: ocupado ? null : () => _cambiarModo(true),
        ),
      ],
    );
  }

  Widget _formulario(BuildContext context, bool ocupado) {
    final tema = Theme.of(context);
    final esquema = tema.colorScheme;
    final ocultar = ref.watch(_ocultarPasswordProvider);
    final borde = OutlineInputBorder(
      borderRadius: BorderRadius.circular(_radio),
      borderSide: BorderSide(color: esquema.outline),
    );
    InputDecoration deco(String etiqueta, {Widget? sufijo}) => InputDecoration(
      labelText: etiqueta,
      border: borde,
      enabledBorder: borde,
      focusedBorder: borde.copyWith(
        borderSide: BorderSide(color: esquema.onSurface, width: 1.6),
      ),
      suffixIcon: sufijo,
    );

    return Column(
        key: const ValueKey('correo'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: ocupado ? null : () => _cambiarModo(false),
              style: TextButton.styleFrom(
                foregroundColor: esquema.onSurface,
                padding: EdgeInsets.zero,
              ),
              icon: const Icon(Icons.arrow_back, size: 20),
              label: const Text('Otras formas de entrar'),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Entra con tu correo',
            style: tema.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Usa el correo y la contraseña de tu cuenta de PaPedir.',
            style: tema.textTheme.bodyMedium?.copyWith(
              color: esquema.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          TextFormField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            decoration: deco('Correo electrónico'),
            validator: (v) => (v == null || !v.contains('@'))
                ? 'Ingresa un correo válido'
                : null,
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _passwordCtrl,
            obscureText: ocultar,
            autofillHints: const [AutofillHints.password],
            decoration: deco(
              'Contraseña',
              sufijo: IconButton(
                tooltip: ocultar ? 'Mostrar' : 'Ocultar',
                icon: Icon(
                  ocultar
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () =>
                    ref.read(_ocultarPasswordProvider.notifier).state =
                        !ocultar,
              ),
            ),
            validator: (v) =>
                (v == null || v.isEmpty) ? 'Ingresa tu contraseña' : null,
            onFieldSubmitted: (_) => ocupado ? null : _submit(),
          ),
          if (widget.onOlvidePassword != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: ocupado ? null : widget.onOlvidePassword,
                style: TextButton.styleFrom(
                  foregroundColor: esquema.onSurface,
                ),
                child: const Text(
                  '¿Olvidaste tu contraseña?',
                  style: TextStyle(decoration: TextDecoration.underline),
                ),
              ),
            )
          else
            const SizedBox(height: 14),
          const SizedBox(height: 6),
          _BotonLogin(
            texto: 'Iniciar sesión',
            relleno: true,
            onPressed: ocupado ? null : _submit,
            cargando: ocupado,
          ),
          if (widget.onIrARegistro != null) ...[
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '¿No tienes cuenta?',
                  style: TextStyle(color: esquema.onSurfaceVariant),
                ),
                TextButton(
                  onPressed: ocupado ? null : widget.onIrARegistro,
                  style: TextButton.styleFrom(
                    foregroundColor: esquema.onSurface,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: const Text(
                    'Regístrate',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
    );
  }
}

/// Botón rectangular de esquinas casi rectas. [relleno]: fondo claro
/// (Google / Iniciar sesión); si no, solo borde.
class _BotonLogin extends StatelessWidget {
  const _BotonLogin({
    required this.texto,
    required this.onPressed,
    this.icono,
    this.relleno = false,
    this.cargando = false,
  });

  final String texto;
  final VoidCallback? onPressed;
  final Widget? icono;
  final bool relleno;
  final bool cargando;

  @override
  Widget build(BuildContext context) {
    final esquema = Theme.of(context).colorScheme;
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    // En tema oscuro el botón relleno es blanco; en claro, casi negro.
    final fondo = oscuro ? Colors.white : const Color(0xFF1B1C1F);
    final letra = oscuro ? const Color(0xFF1B1C1F) : Colors.white;
    final forma = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(_radio),
    );
    const estiloTexto = TextStyle(fontSize: 17, fontWeight: FontWeight.w500);

    final contenido = cargando
        ? SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: relleno ? letra : esquema.onSurface,
            ),
          )
        : Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icono != null) ...[icono!, const SizedBox(width: 14)],
              Flexible(
                child: Text(
                  texto,
                  overflow: TextOverflow.ellipsis,
                  style: estiloTexto,
                ),
              ),
            ],
          );

    // Google es blanco en los dos temas (así lo pide su guía de marca).
    final esGoogle = relleno && icono != null;
    final fondoFinal = esGoogle ? Colors.white : fondo;
    final letraFinal = esGoogle ? const Color(0xFF1B1C1F) : letra;

    if (relleno) {
      return FilledButton(
        onPressed: cargando ? () {} : onPressed,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(_altoBoton),
          backgroundColor: fondoFinal,
          foregroundColor: letraFinal,
          disabledBackgroundColor: fondoFinal.withValues(alpha: 0.6),
          disabledForegroundColor: letraFinal.withValues(alpha: 0.6),
          shape: forma,
          side: esGoogle && !oscuro
              ? BorderSide(color: esquema.outline)
              : BorderSide.none,
          elevation: 0,
        ),
        child: contenido,
      );
    }
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(_altoBoton),
        foregroundColor: esquema.onSurface,
        shape: forma,
        side: BorderSide(color: esquema.onSurface.withValues(alpha: 0.55)),
      ),
      child: contenido,
    );
  }
}

class _CajaError extends StatelessWidget {
  const _CajaError({required this.texto});

  final String texto;

  @override
  Widget build(BuildContext context) {
    final esquema = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: esquema.error, width: 3)),
        color: esquema.error.withValues(alpha: 0.08),
      ),
      child: Text(texto, style: TextStyle(color: esquema.error)),
    );
  }
}

/// "Al unirte ... aceptas nuestros Términos de uso y Política de privacidad".
class _TextoLegalLogin extends ConsumerWidget {
  const _TextoLegalLogin();

  Future<void> _abrir(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    final ok =
        uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No se pudo abrir la liga')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ligas = ref.watch(_ligasLegalesProvider).valueOrNull;
    final esquema = Theme.of(context).colorScheme;
    final base = Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(color: esquema.onSurfaceVariant);

    InlineSpan liga(String texto, String? url) => WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: GestureDetector(
        onTap: url == null ? null : () => _abrir(context, url),
        child: Text(
          texto,
          style: base?.copyWith(
            decoration: TextDecoration.underline,
            decorationColor: esquema.onSurfaceVariant,
          ),
        ),
      ),
    );

    return Text.rich(
      TextSpan(
        style: base,
        children: [
          const TextSpan(
            text: 'Al unirte a nuestra aplicación, aceptas nuestros ',
          ),
          liga('Términos de uso', ligas?.$1),
          const TextSpan(text: ' y '),
          liga('Política de privacidad', ligas?.$2),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}
