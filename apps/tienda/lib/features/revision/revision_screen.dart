import 'package:core/core.dart' show authProvider, dioProvider;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../documentos/documentos_screen.dart';

/// Motivo por el que soporte regresó la solicitud (`motivoRechazo` de
/// GET /auth/me). null si solo está esperando revisión.
final motivoRechazoProvider = FutureProvider.autoDispose<String?>((ref) async {
  final r = await ref.read(dioProvider).get<Map<String, dynamic>>('/auth/me');
  final m = r.data?['motivoRechazo'];
  return m is String && m.trim().isNotEmpty ? m : null;
});

/// Tienda recién registrada o en revisión: primero sube sus documentos
/// (INE, comprobante de domicilio y constancia fiscal) y luego espera a que
/// soporte la apruebe.
class RevisionScreen extends ConsumerWidget {
  const RevisionScreen({super.key});

  Future<void> _revisarDeNuevo(WidgetRef ref) async {
    ref.invalidate(motivoRechazoProvider);
    ref.invalidate(documentosTiendaProvider);
    // Si ya la aprobaron, la app pasa sola a la tienda.
    await ref.read(authProvider.notifier).checkSession();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final motivo = ref.watch(motivoRechazoProvider).valueOrNull;
    final docs = ref.watch(documentosTiendaProvider).valueOrNull;
    final subirPrimero = motivo == null && docs != null && faltanDocumentos(docs);
    final esquema = Theme.of(context).colorScheme;
    final texto = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(subirPrimero ? 'Sube tus documentos' : 'Cuenta en revisión'),
        actions: [
          IconButton(
            tooltip: 'Cerrar sesión',
            icon: const Icon(Icons.logout),
            onPressed: () => ref.read(authProvider.notifier).logout(),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: RefreshIndicator(
            onRefresh: () => _revisarDeNuevo(ref),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Icon(
                  subirPrimero
                      ? Icons.badge_outlined
                      : motivo == null
                      ? Icons.hourglass_top
                      : Icons.edit_note,
                  size: 64,
                  color: motivo == null ? esquema.primary : esquema.error,
                ),
                const SizedBox(height: 12),
                Text(
                  subirPrimero
                      ? 'Último paso: tus documentos'
                      : motivo == null
                      ? 'Estamos revisando tu tienda'
                      : 'Tu solicitud necesita cambios',
                  textAlign: TextAlign.center,
                  style: texto.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  subirPrimero
                      ? 'Sube una foto clara de cada documento obligatorio '
                            '(*). Cuando estén todos, soporte revisa tu tienda '
                            'y te avisamos al aprobarla.'
                      : motivo == null
                      ? 'Soporte revisa tus datos y documentos. Te avisaremos con '
                            'una notificación cuando tu tienda esté aprobada.'
                      : 'Corrige lo que te pide soporte y vuelve a enviar tus '
                            'documentos.',
                  textAlign: TextAlign.center,
                ),
                if (motivo != null) ...[
                  const SizedBox(height: 16),
                  Card(
                    color: esquema.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline,
                            color: esquema.onErrorContainer,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              motivo,
                              style: TextStyle(
                                color: esquema.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                Text('Tus documentos', style: texto.titleMedium),
                const SizedBox(height: 8),
                const ListaDocumentosTienda(),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: () => _revisarDeNuevo(ref),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Revisar estado de mi cuenta'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
