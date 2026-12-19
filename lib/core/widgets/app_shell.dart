import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'decoracion_navidad.dart';
import '../providers/actualizacion_provider.dart';
import '../providers/tabs_provider.dart';
import '../models/tab_item.dart';
import '../services/actualizacion_service.dart';
import '../version_app.dart';
import '../widgets/actualizacion_dialog.dart';
import '../widgets/side_menu.dart';
import '../../features/auth/providers/auth_provider.dart';
import '../../features/dispositivos/providers/dispositivos_provider.dart';
import '../../features/home/presentation/screens/home_screen.dart';
import '../../features/negocio/providers/negocio_provider.dart';
import '../../features/ventas/data/impresion_en_vivo_service.dart';
import '../../features/ventas/data/venta_model.dart';
import '../../features/ventas/providers/ventas_provider.dart';

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  // Una GlobalKey por pestaña abierta. IndexedStack envuelve cada hijo en
  // un Visibility SIN key, así que una ValueKey en el hijo no alcanzaba: al
  // cerrar una pestaña, todas las que estaban a su derecha se corrían de
  // lugar y Flutter las creaba de nuevo desde cero (se perdía el carrito de
  // una venta/compra a medio hacer, lo escrito, la pantalla abierta dentro
  // de la pestaña, etc.). Con GlobalKey Flutter MUEVE el estado de cada
  // pestaña a su nueva posición en vez de recrearlo. Se limpian las keys de
  // las pestañas que ya se cerraron.
  final Map<String, GlobalKey> _keysPestanas = {};

  List<Widget> _contenidoPestanas(List<TabItem> tabs, [String sufijo = '']) {
    final claves = {for (final t in tabs) '${t.id}$sufijo'};
    _keysPestanas.removeWhere((clave, _) => !claves.contains(clave));
    return [
      for (final t in tabs)
        KeyedSubtree(
          key: _keysPestanas.putIfAbsent('${t.id}$sufijo', () => GlobalKey()),
          child: t.contenido,
        ),
    ];
  }

  bool _menuAbierto = false;
  bool _dialogoActualizacionAbierto = false;
  Timer? _actualizacionTimer;

  // Esta es "la PC principal" (con impresora térmica conectada) solo cuando
  // corre como app de escritorio nativa: ni en el navegador (ahí no hay
  // forma de mandar un PDF directo a una impresora sin diálogo) ni en el
  // celular. Solo esta plataforma envía latido de presencia y procesa
  // solicitudes de impresión en vivo, ver PresenciaImpresionRepository.
  final bool _esPcPrincipal = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
  Timer? _latidoTimer;
  final _servicioImpresionEnVivo = ImpresionEnVivoService();
  final _idsSolicitudEnProceso = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tabsState = ref.read(tabsProvider);
      if (tabsState.tabs.isEmpty) {
        ref.read(tabsProvider.notifier).abrirTab(
          TabItem(
            id: 'inicio',
            titulo: 'Inicio',
            icono: Icons.home_outlined,
            contenido: const HomeScreen(),
            cerrable: false,
          ),
        );
      }
    });

    if (_esPcPrincipal) {
      final presencia = ref.read(presenciaImpresionRepositoryProvider);
      presencia.enviarLatido();
      _latidoTimer = Timer.periodic(const Duration(seconds: 25), (_) => presencia.enviarLatido());
    }

    // Reporta este equipo (versión instalada + quién inició sesión) al
    // módulo de Dispositivos. Silencioso: ver DispositivoRepository.reportar.
    final usuario = ref.read(authProvider).usuario;
    ref.read(dispositivoRepositoryProvider).reportar(versionApp: versionApp, usuario: usuario?.nombreCompleto ?? '');

    // Solo en Windows/Android: ver ActualizacionService. No bloquea el
    // arranque -si no hay internet o GitHub no responde a tiempo, sigue de
    // largo sin avisar nada-. Además de una vez al abrir la app, se repite
    // cada 10 minutos mientras quede abierta: así, si alguien deja la app
    // abierta todo el día y se publica una versión nueva mientras tanto, el
    // aviso igual le llega sin que tenga que cerrar y volver a abrir.
    if (ActualizacionService.aplica) {
      _chequearActualizacion();
      _actualizacionTimer = Timer.periodic(const Duration(minutes: 10), (_) => _chequearActualizacion());
    }
  }

  Future<void> _chequearActualizacion() async {
    if (_dialogoActualizacionAbierto) return;
    ActualizacionDisponible? actualizacion;
    try {
      actualizacion = await ActualizacionService.buscarActualizacion();
    } catch (_) {
      // Chequeo automático en segundo plano: un fallo de red no debe
      // interrumpir a nadie con un error cada 10 minutos, a diferencia del
      // botón "Buscar actualizaciones" (ver side_menu.dart), que sí le
      // avisa al usuario cuando el chequeo no se pudo completar.
      return;
    }
    if (actualizacion == null || !mounted) return;
    ref.read(actualizacionDisponibleProvider.notifier).establecer(actualizacion);
    _dialogoActualizacionAbierto = true;
    await mostrarDialogoActualizacion(context, actualizacion);
    _dialogoActualizacionAbierto = false;
  }

  @override
  void dispose() {
    _latidoTimer?.cancel();
    _actualizacionTimer?.cancel();
    super.dispose();
  }

  // Se dispara sola apenas una venta hecha desde el celular pide impresión
  // en vivo (ver RegistrarVentaScreen). No pregunta nada: imprime directo
  // en la impresora configurada en esta PC, sin ningún diálogo. Si falla o
  // no hay impresora configurada, no insiste: la venta ya había quedado
  // como pendienteImpresion, así que sigue disponible ahí para resolverla
  // a mano.
  Future<void> _procesarSolicitudImpresionEnVivo(VentaModel venta) async {
    if (_idsSolicitudEnProceso.contains(venta.id)) return;
    _idsSolicitudEnProceso.add(venta.id);
    try {
      final ventaRepo = ref.read(ventaRepositoryProvider);
      // [venta] ya llegó completa del stream salvo el detalle (que el
      // stream no trae, ver obtenerVentasConSolicitudImpresionEnVivo) —
      // incluida la elección de copia/original, así que no hace falta
      // releer el documento entero de nuevo: alcanza con pedir el detalle.
      // Esa lectura y la del negocio no dependen una de la otra, así que
      // van juntas; la limpieza de la solicitud tampoco espera a nada de
      // esto. Entre los tres ahorros (menos vueltas a Firestore, en
      // paralelo, sin esperar la limpieza) la impresión sale lo antes
      // posible.
      unawaited(ventaRepo.marcarSolicitudImpresionEnVivo(venta.id, false));
      final futureDetalle = ventaRepo.obtenerDetalleVenta(venta.id);
      final futureNegocio = ref.read(negocioRepositoryProvider).obtenerNegocioActual();
      final detalle = await futureDetalle;
      final negocio = await futureNegocio;
      final ventaCompleta = venta.copyWith(detalle: detalle);
      final ok = await _servicioImpresionEnVivo.imprimirSilencioso(ventaCompleta, negocio, forzarCopia: ventaCompleta.solicitudImpresionEsCopia);
      if (ok) {
        await ventaRepo.marcarPendienteImpresion(venta.id, false);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Venta ${ventaCompleta.numeroDocumento} recibida desde el celular: no se pudo imprimir automáticamente, quedó en Pendientes de Impresión.'),
            duration: const Duration(seconds: 8),
          ),
        );
      }
    } finally {
      _idsSolicitudEnProceso.remove(venta.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabsState = ref.watch(tabsProvider);
    final authState = ref.watch(authProvider);
    final usuario = authState.usuario;

    if (_esPcPrincipal) {
      ref.listen<AsyncValue<List<VentaModel>>>(ventasConSolicitudImpresionEnVivoStreamProvider, (previous, next) {
        for (final venta in next.value ?? const <VentaModel>[]) {
          unawaited(_procesarSolicitudImpresionEnVivo(venta));
        }
      });
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF2F3F7),
      body: Stack(
        children: [
          Column(
            children: [
              _barraSuperior(usuario),
              _barraPestanas(tabsState),
              Expanded(
                child: tabsState.tabs.isEmpty
                    ? const SizedBox()
                    : IndexedStack(
                        index: tabsState.indiceActivo,
                        children: _contenidoPestanas(tabsState.tabs),
                      ),
              ),
            ],
          ),
          if (_menuAbierto)
            GestureDetector(
              onTap: () => setState(() => _menuAbierto = false),
              child: Container(color: Colors.black.withOpacity(0.35)),
            ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            left: _menuAbierto ? 0 : -300,
            top: 0,
            bottom: 0,
            child: SideMenu(onCerrar: () => setState(() => _menuAbierto = false)),
          ),
        ],
      ),
    );
  }

  Widget _barraSuperior(dynamic usuario) {
    return SizedBox(
      width: double.infinity,
      height: 64,
      child: Stack(
        children: [
          Positioned.fill(child: _contenidoBarraSuperior(usuario)),
          if (esTemporadaNavidad)
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: GuirnaldaNavidad(colores: [Color(0xFFDC2626), Color(0xFF15803D), Color(0xFF1D4ED8), Color(0xFFEA580C)]),
            ),
        ],
      ),
    );
  }

  Widget _contenidoBarraSuperior(dynamic usuario) {
    return SizedBox(
      width: double.infinity,
      height: 64,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: const BoxDecoration(color: Color(0xFFFDE68A)),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final esAngosto = constraints.maxWidth < 420;
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.menu, color: Color(0xFF0F1B3D)),
                        onPressed: () => setState(() => _menuAbierto = !_menuAbierto),
                      ),
                      const SizedBox(width: 4),
                      Container(
                        width: 36,
                        height: 36,
                        decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
                        child: ClipOval(
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: Image.asset('assets/images/logo.png', fit: BoxFit.cover),
                          ),
                        ),
                      ),
                      if (!esAngosto) ...[
                        const SizedBox(width: 12),
                        Text(
                          'VARIEDADES LOPSI',
                          style: GoogleFonts.poppins(color: const Color(0xFF0F1B3D), fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: 1),
                        ),
                      ],
                    ],
                  ),
                ),
                if (usuario != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: const Color(0xFF0F1B3D).withOpacity(0.15),
                        child: Text(
                          usuario.nombreCompleto.isNotEmpty ? usuario.nombreCompleto[0].toUpperCase() : '?',
                          style: GoogleFonts.poppins(color: const Color(0xFF0F1B3D), fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (!esAngosto) ...[
                        const SizedBox(width: 10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                usuario.nombreCompleto,
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: GoogleFonts.poppins(color: const Color(0xFF0F1B3D), fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                              Text(
                                usuario.rol,
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: GoogleFonts.poppins(color: const Color(0xFF0F1B3D).withOpacity(0.7), fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(Icons.logout, color: Color(0xFF0F1B3D), size: 20),
                        tooltip: 'Cerrar sesión',
                        onPressed: () => ref.read(authProvider.notifier).logout(),
                      ),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _barraPestanas(TabsState tabsState) {
    return Container(
      height: 44,
      color: Colors.white,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        itemCount: tabsState.tabs.length,
        itemBuilder: (context, index) {
          final tab = tabsState.tabs[index];
          final activo = index == tabsState.indiceActivo;
          return GestureDetector(
            onTap: () => ref.read(tabsProvider.notifier).seleccionarTab(index),
            child: Container(
              margin: const EdgeInsets.only(right: 6, top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: activo ? const Color(0xFFFFF8CC) : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: activo ? Border.all(color: const Color(0xFF0F1B3D).withOpacity(0.25)) : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(tab.icono, size: 16, color: activo ? const Color(0xFF0F1B3D) : Colors.grey.shade500),
                  const SizedBox(width: 8),
                  Text(
                    tab.titulo,
                    style: GoogleFonts.poppins(
                      fontSize: 12.5,
                      color: activo ? const Color(0xFF0F1B3D) : Colors.grey.shade600,
                      fontWeight: activo ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  if (tab.cerrable) ...[
                    const SizedBox(width: 4),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => ref.read(tabsProvider.notifier).cerrarTab(tab.id),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.close, size: 14, color: Colors.grey.shade400),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}