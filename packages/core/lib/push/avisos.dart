import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';

import 'fcm_service.dart';
import 'local_notifications_service.dart';

/// Listener global de Cloud Messaging para Cliente y Tienda (ACUERDOS §13).
///
/// - App abierta: `onMessage` → se muestra con `flutter_local_notifications`.
/// - App en segundo plano: Android la muestra; al tocarla, `onMessageOpenedApp`.
/// - App cerrada: Android la muestra; al tocarla, `getInitialMessage()`.
///
/// En los tres casos, al tocarla se llama [alTocar] con `message.data`
/// (por ejemplo `pedidoId`).
Future<void> escucharAvisos(
  FcmService fcm, {
  required void Function(Map<String, dynamic> datos) alTocar,
}) {
  return fcm.listenMessages(
    onForegroundMessage: (mensaje) {
      final aviso = mensaje.notification;
      LocalNotificationsService.instance.mostrarAviso(
        titulo: aviso?.title ?? '${mensaje.data['titulo'] ?? 'PaPedir'}',
        cuerpo: aviso?.body ?? '${mensaje.data['cuerpo'] ?? ''}',
        payload: jsonEncode(mensaje.data),
      );
    },
    onNotificationTap: (mensaje) => alTocar(mensaje.data),
  );
}

/// Convierte el payload de una notificación local de vuelta a sus datos.
Map<String, dynamic> datosDeAviso(String? payload) {
  if (payload == null || payload.isEmpty) return const {};
  try {
    final datos = jsonDecode(payload);
    return datos is Map<String, dynamic> ? datos : const {};
  } catch (_) {
    return const {};
  }
}

/// Ejecuta [accion] cuando la pantalla ya se dibujó (al abrir la app desde
/// una notificación, el inicio todavía se está construyendo).
void despuesDelCuadro(VoidCallback accion) {
  WidgetsBinding.instance.addPostFrameCallback((_) => accion());
  WidgetsBinding.instance.ensureVisualUpdate();
}

/// Handler para `FirebaseMessaging.onBackgroundMessage` (app en segundo plano
/// o cerrada). Corre en un isolate aparte; Android ya muestra la notificación,
/// así que no hace falta hacer nada más aquí.
@pragma('vm:entry-point')
Future<void> avisoEnSegundoPlano(RemoteMessage mensaje) async {}
