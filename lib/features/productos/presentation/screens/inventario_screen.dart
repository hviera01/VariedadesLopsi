import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../data/producto_model.dart';
import '../../data/producto_export_service.dart';
import '../../providers/productos_provider.dart';
import '../../../categorias/providers/categorias_provider.dart';
import '../../../../core/utils/busqueda_productos.dart';
import '../../../../core/utils/formato_moneda.dart';
import '../../../../core/utils/exportador.dart';
import '../widgets/producto_form_dialog.dart';
import '../widgets/detalle_producto_dialog.dart';
import '../../../../core/widgets/imagen_zoom_dialog.dart';
import '../widgets/importar_inventario_dialog.dart';
import '../widgets/ajuste_stock_dialog.dart';
import '../widgets/historial_stock_dialog.dart';
import '../widgets/historial_movimientos_dialog.dart';
import '../../../../core/widgets/pdf_preview_dialog.dart';
import '../widgets/ticket_opciones_dialog.dart';
import 'package:printing/printing.dart';
import '../../../negocio/data/negocio_model.dart';
import '../../../negocio/providers/negocio_provider.dart';
import '../../../negocio/presentation/widgets/acceso_especial.dart';
import '../../../../core/widgets/barcode_scanner_screen.dart';
import '../../../../core/utils/codigo_barras_utils.dart';
import '../../../../core/utils/permisos_usuario.dart';

class InventarioScreen extends ConsumerStatefulWidget {
  const InventarioScreen({super.key});

  @override
  ConsumerState<InventarioScreen> createState() => _InventarioScreenState();
}

class _InventarioScreenState extends ConsumerState<InventarioScreen> {
  final _busquedaController = TextEditingController();
  final _focusNode = FocusNode();
  final _servicioExport = ProductoExportService();
  final _scrollController = ScrollController();
  // Alto real de cada fila de la tabla (64) + el divisor (1): para poder
  // llevar el scroll a la fila seleccionada al navegar con el teclado.
  static const _altoFila = 65.0;
  String? _filaSeleccionada;
  String? _columnaOrden;
  bool _ordenAscendente = false;
  // Cuando la búsqueda viene de escanear un código de barras se filtra por
  // coincidencia exacta de código, no con el buscador difuso (que con
  // códigos largos puede "acercarse" a varios productos distintos).
  bool _busquedaPorCodigoBarras = false;
  List<ProductoModel> _listaActual = [];
  // null = todas las categorías.
  String? _categoriaFiltro;
  // Elegir una categoría sola (sin buscar) no debe mostrar nada en la vista
  // "Productos filtrados": hay que buscar (aunque sea con el cuadro de texto
  // vacío) para que se aplique.
  bool _seBusco = false;

  // Filtrar+ordenar de nuevo con cada tap de una fila (que también pasa por
  // setState, para pintar la selección) hacía sentir lenta la lista entera
  // -con más de mil productos, recalcular todo en cada clic se notaba-. Se
  // cachea el resultado y solo se recalcula si de verdad cambió algo que
  // afecta qué se muestra (no la fila seleccionada).
  List<ProductoModel>? _listaCacheada;
  Object? _clavesListaCacheada;

  // Este negocio no cobra ISV: el precio guardado es el precio real, sin
  // ningún desglose ni conversión.
  double _precioMostrado(ProductoModel p) => p.precioVenta;

  @override
  void dispose() {
    _busquedaController.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _buscar() {
    setState(() {
      _busquedaPorCodigoBarras = false;
      _seBusco = true;
    });
    ref.read(inventarioBusquedaProvider.notifier).actualizar(_busquedaController.text.trim());
  }

  bool _coincideExacto(ProductoModel p, String texto) => p.codigoBarras.trim() == texto || p.codigo.trim() == texto;

  Future<void> _escanear() async {
    final codigo = await escanearCodigoBarras(context);
    if (codigo == null || codigo.isEmpty || !mounted) return;
    var texto = codigo.trim();
    final productos = ref.read(productosStreamProvider).value ?? [];
    // Si el código escaneado no matchea a nada, se prueban otras variantes
    // válidas del mismo código (ver variantesCodigoBarras): corrige tanto
    // el código leído al revés (algunos celulares) como el "0" que iPhone
    // agrega al principio de los códigos UPC-A (Android no lo agrega).
    if (!productos.any((p) => _coincideExacto(p, texto))) {
      for (final variante in variantesCodigoBarras(texto)) {
        if (productos.any((p) => _coincideExacto(p, variante))) {
          texto = variante;
          break;
        }
      }
    }
    _busquedaController.text = texto;
    setState(() => _busquedaPorCodigoBarras = true);
    ref.read(inventarioBusquedaProvider.notifier).actualizar(texto);
  }

  void _limpiarBusqueda() {
    _busquedaController.clear();
    ref.read(inventarioBusquedaProvider.notifier).actualizar('');
    setState(() {
      _filaSeleccionada = null;
      _busquedaPorCodigoBarras = false;
    });
  }

  Future<void> _abrirFormulario([ProductoModel? producto]) async {
    if (producto != null) {
      final resultado = await verificarAccesoEspecial(context, ref, PermisosEspeciales.inventarioEditarProducto);
      if (!mounted) return;
      if (!resultado.autorizado) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No tenés permiso para editar productos')));
        return;
      }
    }
    if (!mounted) return;
    showDialog(context: context, builder: (context) => ProductoFormDialog(producto: producto));
  }

  Future<void> _abrirAjusteStock(ProductoModel producto) async {
    final resultado = await verificarAccesoEspecial(context, ref, PermisosEspeciales.inventarioAjustarStock);
    if (!mounted) return;
    if (!resultado.autorizado) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No tenés permiso para ajustar existencias')));
      return;
    }
    showDialog(context: context, builder: (context) => AjusteStockDialog(producto: producto, usuarioAutoriza: resultado.usuarioAutoriza));
  }

  void _abrirHistorial(ProductoModel producto) {
    showDialog(context: context, builder: (context) => HistorialStockDialog(producto: producto));
  }

  void _abrirHistorialMovimientos(ProductoModel producto, String tipo) {
    showDialog(context: context, builder: (context) => HistorialMovimientosDialog(producto: producto, tipo: tipo));
  }

  void _abrirImportar() {
    showDialog(context: context, builder: (context) => const ImportarInventarioDialog());
  }

  Future<void> _exportarExcel(Map<String, String> mapaCategorias) async {
    if (_listaActual.isEmpty) return;
    final bytes = await _servicioExport.generarExcel(_listaActual, mapaCategorias);
    await guardarOCompartirArchivo(bytes, 'inventario.xlsx');
  }

  void _exportarPdf(Map<String, String> mapaCategorias) {
    if (_listaActual.isEmpty) return;
    showDialog(
      context: context,
      builder: (context) => PdfPreviewDialog(
        titulo: 'Vista previa · Inventario',
        nombreArchivo: 'inventario.pdf',
        generarPdf: () => _servicioExport.generarPdfInventario(_listaActual, mapaCategorias),
      ),
    );
  }

  Future<void> _imprimirTicketGrid(Map<String, String> mapaCategorias) async {
    if (_listaActual.isEmpty) return;
    final campos = await showDialog<Set<String>>(context: context, builder: (context) => const TicketOpcionesDialog());
    if (campos == null || !mounted) return;
    final negocio = await ref.read(negocioRepositoryProvider).obtenerNegocioActual();
    if (!mounted) return;
    final impresora = negocio.impresoraTermicaUrl.isEmpty ? null : Printer(url: negocio.impresoraTermicaUrl, name: negocio.impresoraTermicaNombre);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => PdfPreviewDialog(
        titulo: 'Vista previa · Ticket',
        nombreArchivo: 'ticket_inventario.pdf',
        generarPdf: () => _servicioExport.generarPdfTicket(_listaActual, mapaCategorias, campos),
        impresora: impresora,
      ),
    );
  }

  /// Pide la cantidad de etiquetas a imprimir, igual que "¿Cuántas etiquetas
  /// desea imprimir?" del sistema viejo. Devuelve null si se cancela.
  Future<int?> _pedirCantidadEtiquetas() async {
    final controller = TextEditingController(text: '1');
    final cantidad = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Cantidad a imprimir', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          style: GoogleFonts.poppins(fontSize: 14),
          decoration: InputDecoration(
            labelText: '¿Cuántas etiquetas desea imprimir?',
            labelStyle: GoogleFonts.poppins(fontSize: 12.5),
            filled: true,
            fillColor: const Color(0xFFE8EAF0),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancelar', style: GoogleFonts.poppins())),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0F1B3D)),
            onPressed: () => Navigator.pop(context, int.tryParse(controller.text.trim())),
            child: Text('Aceptar', style: GoogleFonts.poppins()),
          ),
        ],
      ),
    );
    return (cantidad != null && cantidad > 0) ? cantidad : null;
  }

  Future<void> _abrirCodigoBarras(ProductoModel producto) async {
    final cantidad = await _pedirCantidadEtiquetas();
    if (cantidad == null || !mounted) return;
    final negocio = await ref.read(negocioRepositoryProvider).obtenerNegocioActual();
    if (!mounted) return;

    // Igual que Registrar Venta y Cierre de Caja: con "imprimir sin
    // preguntar" activo en Negocio, la etiqueta se manda directo a imprimir
    // sin mostrar la vista previa ni pedir un clic extra en "Imprimir". En
    // escritorio real esto tiene que ser directPrintPdf con la impresora
    // explícita -layoutPdf en Windows SIEMPRE abre el diálogo nativo de
    // "Configurar impresión", sin importar el modo configurado-.
    if (negocio.modoImpresion == ModoImpresion.directo) {
      if (kIsWeb) {
        try {
          await Printing.layoutPdf(
            onLayout: (_) => _servicioExport.generarPdfCodigoBarras(producto, negocio, cantidad: cantidad),
            name: 'codigo_${producto.codigo}.pdf',
          );
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo imprimir el código de barras: $e')));
          }
        }
        return;
      }
      if (negocio.impresoraEtiquetasUrl.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No hay impresora de etiquetas configurada')));
        }
        return;
      }
      try {
        final impresoraDirecta = Printer(url: negocio.impresoraEtiquetasUrl, name: negocio.impresoraEtiquetasNombre);
        await Printing.directPrintPdf(
          printer: impresoraDirecta,
          onLayout: (_) => _servicioExport.generarPdfCodigoBarras(producto, negocio, cantidad: cantidad),
        );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo imprimir el código de barras: $e')));
        }
      }
      return;
    }

    final impresora = negocio.impresoraEtiquetasUrl.isEmpty ? null : Printer(url: negocio.impresoraEtiquetasUrl, name: negocio.impresoraEtiquetasNombre);
    showDialog(
      context: context,
      builder: (context) => PdfPreviewDialog(
        titulo: 'Código de barras · ${producto.nombre}',
        nombreArchivo: 'codigo_${producto.codigo}.pdf',
        generarPdf: () => _servicioExport.generarPdfCodigoBarras(producto, negocio, cantidad: cantidad),
        impresora: impresora,
      ),
    );
  }

  void _alternarOrden(String columna) {
    setState(() {
      if (_columnaOrden == columna) {
        _ordenAscendente = !_ordenAscendente;
      } else {
        _columnaOrden = columna;
        _ordenAscendente = false;
      }
    });
  }

  List<ProductoModel> _listaFiltradaYOrdenada(List<ProductoModel> productos, String vista, String busqueda) {
    final claves = (productos, vista, busqueda, _categoriaFiltro, _busquedaPorCodigoBarras, _columnaOrden, _ordenAscendente, _seBusco);
    if (_clavesListaCacheada == claves) return _listaCacheada!;

    var lista = productos;
    if (vista == 'bajo') {
      lista = lista.where((p) => p.stock < 3).toList();
    }
    if (_categoriaFiltro != null) {
      lista = lista.where((p) => p.idCategoria == _categoriaFiltro).toList();
    }
    if (busqueda.isNotEmpty) {
      lista = _busquedaPorCodigoBarras
          ? lista.where((p) => p.codigoBarras.trim() == busqueda || p.codigo.trim() == busqueda).toList()
          : filtrarProductos(lista, busqueda, texto: (p) => p.textoBusqueda, codigos: (p) => p.codigosBusqueda);
    } else if (vista == 'filtrados' && !_seBusco) {
      lista = [];
    }
    lista = _ordenarLista(lista);

    _clavesListaCacheada = claves;
    _listaCacheada = lista;
    return lista;
  }

  List<ProductoModel> _ordenarLista(List<ProductoModel> lista) {
    if (_columnaOrden == null) return lista;
    final copia = [...lista];
    copia.sort((a, b) {
      int comparacion;
      switch (_columnaOrden) {
        case 'codigo':
          comparacion = a.codigo.compareTo(b.codigo);
          break;
        case 'nombre':
          comparacion = a.nombre.compareTo(b.nombre);
          break;
        case 'existencia':
          comparacion = a.stock.compareTo(b.stock);
          break;
        case 'precioVenta':
          comparacion = a.precioVenta.compareTo(b.precioVenta);
          break;
        case 'precioCompra':
          comparacion = a.precioCompra.compareTo(b.precioCompra);
          break;
        default:
          comparacion = 0;
      }
      return _ordenAscendente ? comparacion : -comparacion;
    });
    return copia;
  }

  void _moverSeleccion(int delta) {
    if (_listaActual.isEmpty) return;
    final indiceActual = _filaSeleccionada == null ? -1 : _listaActual.indexWhere((p) => p.id == _filaSeleccionada);
    var nuevoIndice = indiceActual + delta;
    if (nuevoIndice < 0) nuevoIndice = 0;
    if (nuevoIndice >= _listaActual.length) nuevoIndice = _listaActual.length - 1;
    setState(() => _filaSeleccionada = _listaActual[nuevoIndice].id);
    _asegurarFilaVisible(nuevoIndice);
  }

  // Lleva el scroll hasta la fila recién seleccionada si quedó tapada arriba
  // o abajo del área visible (solo aplica a la tabla de escritorio, con
  // alto de fila fijo; en las tarjetas de móvil no se usa flecha del
  // teclado para navegar).
  void _asegurarFilaVisible(int indice) {
    if (!_scrollController.hasClients) return;
    final posicion = _scrollController.position;
    final inicioFila = indice * _altoFila;
    final finFila = inicioFila + _altoFila;
    if (inicioFila < posicion.pixels) {
      _scrollController.jumpTo(inicioFila);
    } else if (finFila > posicion.pixels + posicion.viewportDimension) {
      _scrollController.jumpTo(finFila - posicion.viewportDimension);
    }
  }

  KeyEventResult _manejarTeclado(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        _moverSeleccion(1);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        _moverSeleccion(-1);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _tomarFoco() {
    if (!_focusNode.hasFocus) _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final productosAsync = ref.watch(productosStreamProvider);
    final categoriasAsync = ref.watch(categoriasStreamProvider);
    final busqueda = ref.watch(inventarioBusquedaProvider);
    final vista = ref.watch(inventarioVistaProvider);
    final categoriasLista = categoriasAsync.value ?? <dynamic>[];
    final Map<String, String> mapaCategorias = {
      for (final c in categoriasLista) c.id as String: c.descripcion as String,
    };

    return Container(
      color: const Color(0xFFF2F3F7),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final esMovil = constraints.maxWidth < 720;
          return Padding(
            padding: EdgeInsets.all(esMovil ? 14 : 26),
            child: NestedScrollView(
              headerSliverBuilder: (context, innerBoxIsScrolled) => [
                SliverToBoxAdapter(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      Text('Inventario', style: GoogleFonts.poppins(fontSize: esMovil ? 19 : 22, fontWeight: FontWeight.w700, color: const Color(0xFF1A1A1A))),
                      productosAsync.when(
                        data: (productos) {
                          final valorCompra = productos.fold<double>(0, (s, p) => s + (p.stock * p.precioCompra));
                          final valorVenta = productos.fold<double>(0, (s, p) => s + (p.stock * _precioMostrado(p)));
                          return Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _badgeInfo('${productos.length} productos', const Color(0xFF0F1B3D)),
                              _badgeInfo('Valor compra ${formatearMoneda(valorCompra)}', const Color(0xFF3B82F6)),
                              _badgeInfo('Valor venta ${formatearMoneda(valorVenta)}', const Color(0xFF16A34A)),
                            ],
                          );
                        },
                        loading: () => const SizedBox(),
                        error: (e, st) => const SizedBox(),
                      ),
                    ],
                  ),
                ),
                SliverToBoxAdapter(child: const SizedBox(height: 16)),
                SliverToBoxAdapter(
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      SizedBox(width: esMovil ? constraints.maxWidth : 220, child: _selectorVista(vista)),
                      SizedBox(width: esMovil ? constraints.maxWidth : 340, child: _buscador(busqueda)),
                      SizedBox(width: esMovil ? constraints.maxWidth : 200, child: _selectorCategoria(categoriasLista)),
                      OutlinedButton.icon(
                        onPressed: () => ref.invalidate(productosStreamProvider),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: Text('Refrescar', style: GoogleFonts.poppins(fontSize: 13)),
                        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF1A1A1A), side: const BorderSide(color: Color(0xFFB6BCC7)), padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                      ),
                      OutlinedButton.icon(
                        onPressed: _abrirImportar,
                        icon: const Icon(Icons.upload_file_outlined, size: 18),
                        label: Text('Importar', style: GoogleFonts.poppins(fontSize: 13)),
                        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF1A1A1A), side: const BorderSide(color: Color(0xFFB6BCC7)), padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _exportarExcel(mapaCategorias),
                        icon: const Icon(Icons.grid_on_outlined, size: 18),
                        label: Text('Excel', style: GoogleFonts.poppins(fontSize: 13)),
                        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF1A1A1A), side: const BorderSide(color: Color(0xFFB6BCC7)), padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _exportarPdf(mapaCategorias),
                        icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                        label: Text('PDF', style: GoogleFonts.poppins(fontSize: 13)),
                        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF1A1A1A), side: const BorderSide(color: Color(0xFFB6BCC7)), padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _imprimirTicketGrid(mapaCategorias),
                        icon: const Icon(Icons.receipt_long_outlined, size: 18),
                        label: Text('Ticket', style: GoogleFonts.poppins(fontSize: 13)),
                        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF1A1A1A), side: const BorderSide(color: Color(0xFFB6BCC7)), padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                      ),
                      if (puedeRealizarAccion(ref, PermisosEspeciales.inventarioCrearProducto))
                        FilledButton.icon(
                          onPressed: () => _abrirFormulario(),
                          icon: const Icon(Icons.add, size: 18),
                          label: Text('Nuevo Producto', style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600)),
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0F1B3D), padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                        ),
                    ],
                  ),
                ),
                SliverToBoxAdapter(child: const SizedBox(height: 18)),
              ],
              body: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFAEB4C0), width: 1.3),
                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.14), blurRadius: 26, offset: const Offset(0, 12))],
                ),
                child: productosAsync.when(
                      data: (productos) {
                        final lista = _listaFiltradaYOrdenada(productos, vista, busqueda);
                        _listaActual = lista;

                        if (lista.isEmpty) {
                          return Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.inventory_2_outlined, size: 56, color: Colors.grey.shade300),
                                const SizedBox(height: 12),
                                Text(
                                  vista == 'filtrados' && !_seBusco ? 'Escribí algo (o elegí una categoría) y presioná buscar' : 'No hay productos encontrados',
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.poppins(color: Colors.grey.shade500),
                                ),
                              ],
                            ),
                          );
                        }

                        return Focus(
                          focusNode: _focusNode,
                          onKeyEvent: _manejarTeclado,
                          child: esMovil ? _tarjetas(lista, mapaCategorias) : _tabla(lista, mapaCategorias),
                        );
                      },
                      loading: () => const Center(child: CircularProgressIndicator(color: Color(0xFF0F1B3D))),
                      error: (e, st) => Center(child: Text('Error: $e', style: GoogleFonts.poppins(color: Colors.red))),
                    ),
                  ),
            ),
          );
        },
      ),
    );
  }

  Widget _badgeInfo(String texto, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: color.withOpacity(0.1), borderRadius: BorderRadius.circular(20)),
      child: Text(texto, style: GoogleFonts.poppins(fontSize: 11.5, fontWeight: FontWeight.w600, color: color)),
    );
  }

  void _verFoto(ProductoModel producto) {
    showDialog(context: context, builder: (context) => ImagenZoomDialog(url: producto.imagenUrl));
  }

  // Doble tap/doble clic en un producto (tabla o tarjeta): una card de solo
  // lectura con toda su info, para consultar rápido sin tener que abrir el
  // formulario de edición.
  void _verDetalle(ProductoModel producto, Map<String, String> mapaCategorias) {
    showDialog(
      context: context,
      builder: (context) => DetalleProductoDialog(producto: producto, categoria: mapaCategorias[producto.idCategoria] ?? '-'),
    );
  }

  Widget _tabla(List<ProductoModel> lista, Map<String, String> mapaCategorias) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final ancho = constraints.maxWidth;
        final mostrarDescripcion = ancho >= 1050;
        final mostrarCategoria = ancho >= 850;

        return Column(
          children: [
            Container(
              height: 48,
              decoration: BoxDecoration(color: const Color(0xFFECEEF3), borderRadius: const BorderRadius.vertical(top: Radius.circular(16)), border: Border(bottom: BorderSide(color: Colors.grey.shade300))),
              child: Row(
                children: [
                  _celdaHeader(texto: 'CÓDIGO', flex: 12, columnaOrdenKey: 'codigo'),
                  _celdaHeader(texto: 'NOMBRE', flex: 24, columnaOrdenKey: 'nombre'),
                  if (mostrarDescripcion) _celdaHeader(texto: 'DESCRIPCIÓN', flex: 20),
                  if (mostrarCategoria) _celdaHeader(texto: 'CATEGORÍA', flex: 17),
                  _celdaHeader(texto: 'EXISTENCIA', flex: 12, columnaOrdenKey: 'existencia'),
                  _celdaHeader(texto: 'P. VENTA', flex: 14, columnaOrdenKey: 'precioVenta'),
                  _celdaHeader(texto: 'P. COMPRA', flex: 14, columnaOrdenKey: 'precioCompra'),
                  _celdaHeader(texto: 'ESTADO', flex: 11),
                  _celdaHeaderAcciones(),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                controller: _scrollController,
                cacheExtent: 800,
                itemCount: lista.length,
                separatorBuilder: (context, index) => Divider(height: 1, thickness: 1, color: Colors.grey.shade200),
                itemBuilder: (context, index) {
                  final producto = lista[index];
                  final bajoStock = producto.stock < 3;
                  final seleccionada = _filaSeleccionada == producto.id;

                  return InkWell(
                    onTap: () {
                      _tomarFoco();
                      setState(() => _filaSeleccionada = seleccionada ? null : producto.id);
                    },
                    onDoubleTap: () => _verDetalle(producto, mapaCategorias),
                    child: Container(
                      color: seleccionada ? const Color(0xFFFBEAEA) : Colors.white,
                      // Alto mínimo en vez de fijo: el nombre de producto ya no se
                      // corta con "...", así que la fila necesita poder crecer si el
                      // nombre ocupa más de una línea. IntrinsicHeight mide ese alto
                      // real para poder seguir "estirando" (stretch) las demás celdas
                      // a la misma altura, sin perder el alto mínimo de 64 de antes.
                      constraints: const BoxConstraints(minHeight: 64),
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _celdaTabla(
                              flex: 12,
                              child: Row(
                                children: [
                                  if (producto.imagenUrl.isNotEmpty)
                                    InkWell(
                                      onTap: () => _verFoto(producto),
                                      borderRadius: BorderRadius.circular(6),
                                      child: const Padding(
                                        padding: EdgeInsets.only(right: 6),
                                        child: Icon(Icons.photo_outlined, size: 15, color: Color(0xFF0F1B3D)),
                                      ),
                                    ),
                                  Flexible(child: Text(producto.codigo, maxLines: 2, overflow: TextOverflow.ellipsis, style: GoogleFonts.poppins(fontSize: 12.5, color: const Color(0xFF3F434A)))),
                                ],
                              ),
                            ),
                            _celdaTabla(flex: 24, child: Text(producto.nombre, style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w600, color: const Color(0xFF1A1A1A)))),
                            if (mostrarDescripcion)
                              _celdaTabla(flex: 20, child: Text(producto.descripcion.isEmpty ? '-' : producto.descripcion, maxLines: 2, overflow: TextOverflow.ellipsis, style: GoogleFonts.poppins(fontSize: 12, color: Colors.grey.shade600))),
                            if (mostrarCategoria)
                              _celdaTabla(flex: 17, child: Text(mapaCategorias[producto.idCategoria] ?? '-', maxLines: 2, overflow: TextOverflow.ellipsis, style: GoogleFonts.poppins(fontSize: 12.5, color: const Color(0xFF3F434A)))),
                            _celdaTabla(
                              flex: 12,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(color: bajoStock ? const Color(0xFFFCE4E4) : const Color(0xFFEFF4FF), borderRadius: BorderRadius.circular(8)),
                                  child: Text(producto.stock.toString(), style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w700, color: bajoStock ? const Color(0xFF0F1B3D) : const Color(0xFF3B82F6))),
                                ),
                              ),
                            ),
                            _celdaTabla(flex: 14, child: Text(formatearMoneda(_precioMostrado(producto)), maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.poppins(fontSize: 12.5, color: const Color(0xFF3F434A)))),
                            _celdaTabla(flex: 14, child: Text(formatearMoneda(producto.precioCompra), maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.poppins(fontSize: 12.5, color: const Color(0xFF3F434A)))),
                            _celdaTabla(
                              flex: 11,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                  decoration: BoxDecoration(color: producto.estado ? const Color(0xFFE8F8EE) : Colors.grey.shade200, borderRadius: BorderRadius.circular(8)),
                                  child: Text(producto.estado ? 'Activo' : 'Inactivo', maxLines: 1, style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: producto.estado ? const Color(0xFF16A34A) : Colors.grey.shade600)),
                                ),
                              ),
                            ),
                            _celdaAcciones(producto),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _tarjetas(List<ProductoModel> lista, Map<String, String> mapaCategorias) {
    return ListView.separated(
      padding: const EdgeInsets.all(14),
      cacheExtent: 800,
      itemCount: lista.length,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final p = lista[index];
        final bajoStock = p.stock < 3;
        final seleccionada = _filaSeleccionada == p.id;
        return InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            _tomarFoco();
            setState(() => _filaSeleccionada = seleccionada ? null : p.id);
          },
          onDoubleTap: () => _verDetalle(p, mapaCategorias),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: seleccionada ? const Color(0xFFFBEAEA) : Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: seleccionada ? const Color(0xFF0F1B3D) : const Color(0xFFC7CBD3))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (p.imagenUrl.isNotEmpty)
                      InkWell(
                        onTap: () => _verFoto(p),
                        borderRadius: BorderRadius.circular(6),
                        child: const Padding(
                          padding: EdgeInsets.only(right: 6, top: 2),
                          child: Icon(Icons.photo_outlined, size: 18, color: Color(0xFF0F1B3D)),
                        ),
                      ),
                    Expanded(child: Text(p.nombre, style: GoogleFonts.poppins(fontSize: 14.5, fontWeight: FontWeight.w700, color: const Color(0xFF1A1A1A)))),
                    _celdaAccionesMovil(p),
                  ],
                ),
                if (p.descripcion.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(p.descripcion, style: GoogleFonts.poppins(fontSize: 12, color: Colors.grey.shade600)),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _chipInfo('Código', p.codigo),
                    _chipInfo('Categoría', mapaCategorias[p.idCategoria] ?? '-'),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(color: bajoStock ? const Color(0xFFFCE4E4) : const Color(0xFFEFF4FF), borderRadius: BorderRadius.circular(8)),
                      child: Text('Existencia: ${p.stock}', style: GoogleFonts.poppins(fontSize: 11.5, fontWeight: FontWeight.w700, color: bajoStock ? const Color(0xFF0F1B3D) : const Color(0xFF3B82F6))),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(color: p.estado ? const Color(0xFFE8F8EE) : Colors.grey.shade200, borderRadius: BorderRadius.circular(8)),
                      child: Text(p.estado ? 'Activo' : 'Inactivo', style: GoogleFonts.poppins(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.estado ? const Color(0xFF16A34A) : Colors.grey.shade600)),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    Text('Venta: ${formatearMoneda(_precioMostrado(p))}', style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    Text('Compra: ${formatearMoneda(p.precioCompra)}', style: GoogleFonts.poppins(fontSize: 12.5, color: Colors.grey.shade600)),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _chipInfo(String label, String valor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: const Color(0xFFE8EAF0), borderRadius: BorderRadius.circular(8)),
      child: Text('$label: $valor', style: GoogleFonts.poppins(fontSize: 11.5, color: const Color(0xFF3F434A))),
    );
  }

  Widget _celdaHeader({required String texto, required int flex, String? columnaOrdenKey}) {
    final activa = columnaOrdenKey != null && _columnaOrden == columnaOrdenKey;
    return Expanded(
      flex: flex,
      child: InkWell(
        onTap: columnaOrdenKey == null ? null : () => _alternarOrden(columnaOrdenKey),
        child: Container(
          height: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: const BoxDecoration(border: Border(right: BorderSide(color: Color(0xFFD6D9E0), width: 1))),
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(texto, maxLines: 1, overflow: TextOverflow.ellipsis, style: GoogleFonts.poppins(fontSize: 10.5, fontWeight: FontWeight.w700, color: activa ? const Color(0xFF0F1B3D) : const Color(0xFF666A72), letterSpacing: 0.35)),
              ),
              if (columnaOrdenKey != null) ...[
                const SizedBox(width: 4),
                Icon(activa ? (_ordenAscendente ? Icons.arrow_upward : Icons.arrow_downward) : Icons.unfold_more, size: 13, color: activa ? const Color(0xFF0F1B3D) : Colors.grey.shade400),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _celdaHeaderAcciones() {
    return Container(width: 76, height: double.infinity, alignment: Alignment.center, child: Text('ACCIONES', maxLines: 1, style: GoogleFonts.poppins(fontSize: 9.5, fontWeight: FontWeight.w700, color: const Color(0xFF666A72), letterSpacing: 0.25)));
  }

  Widget _celdaTabla({required int flex, required Widget child}) {
    return Expanded(
      flex: flex,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: const BoxDecoration(border: Border(right: BorderSide(color: Color(0xFFC7CBD3), width: 1))),
        alignment: Alignment.centerLeft,
        child: child,
      ),
    );
  }

  Widget _celdaAcciones(ProductoModel producto) {
    return Container(
      width: 76,
      height: double.infinity,
      alignment: Alignment.center,
      child: PopupMenuButton<String>(
        tooltip: 'Más acciones',
        padding: EdgeInsets.zero,
        icon: Container(width: 34, height: 34, decoration: BoxDecoration(color: const Color(0xFFF3F4F6), borderRadius: BorderRadius.circular(9), border: Border.all(color: const Color(0xFFDFE1E6))), child: const Icon(Icons.more_vert, size: 21, color: Color(0xFF454950))),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        elevation: 8,
        position: PopupMenuPosition.under,
        onSelected: (valor) => _manejarAccion(valor, producto),
        itemBuilder: (context) => _opcionesMenu(),
      ),
    );
  }

  Widget _celdaAccionesMovil(ProductoModel producto) {
    return PopupMenuButton<String>(
      tooltip: 'Más acciones',
      padding: EdgeInsets.zero,
      icon: Container(width: 32, height: 32, decoration: BoxDecoration(color: const Color(0xFFF3F4F6), borderRadius: BorderRadius.circular(9), border: Border.all(color: const Color(0xFFDFE1E6))), child: const Icon(Icons.more_vert, size: 19, color: Color(0xFF454950))),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 8,
      position: PopupMenuPosition.under,
      onSelected: (valor) => _manejarAccion(valor, producto),
      itemBuilder: (context) => _opcionesMenu(),
    );
  }

  void _manejarAccion(String valor, ProductoModel producto) {
    switch (valor) {
      case 'editar':
        _abrirFormulario(producto);
        break;
      case 'ajustar':
        _abrirAjusteStock(producto);
        break;
      case 'historial_stock':
        _abrirHistorial(producto);
        break;
      case 'historial_ventas':
        _abrirHistorialMovimientos(producto, 'ventas');
        break;
      case 'historial_compras':
        _abrirHistorialMovimientos(producto, 'compras');
        break;
      case 'lotes_costo':
        _abrirHistorialMovimientos(producto, 'lotes');
        break;
      case 'codigo_barras':
        _abrirCodigoBarras(producto);
        break;
    }
  }

  List<PopupMenuEntry<String>> _opcionesMenu() {
    return [
      _opcionMenu(valor: 'editar', icono: Icons.edit_outlined, texto: 'Editar producto'),
      _opcionMenu(valor: 'ajustar', icono: Icons.tune, texto: 'Ajustar existencia'),
      const PopupMenuDivider(),
      _opcionMenu(valor: 'historial_stock', icono: Icons.history, texto: 'Historial de existencia'),
      _opcionMenu(valor: 'historial_ventas', icono: Icons.point_of_sale_outlined, texto: 'Historial de ventas'),
      _opcionMenu(valor: 'historial_compras', icono: Icons.shopping_cart_outlined, texto: 'Historial de compras'),
      _opcionMenu(valor: 'lotes_costo', icono: Icons.layers_outlined, texto: 'Costos por lote (FIFO)'),
      const PopupMenuDivider(),
      _opcionMenu(valor: 'codigo_barras', icono: Icons.qr_code_2_outlined, texto: 'Código de barras'),
    ];
  }

  PopupMenuItem<String> _opcionMenu({required String valor, required IconData icono, required String texto}) {
    return PopupMenuItem<String>(
      value: valor,
      height: 44,
      child: Row(children: [Icon(icono, size: 19, color: const Color(0xFF4B4F58)), const SizedBox(width: 12), Text(texto, style: GoogleFonts.poppins(fontSize: 12.5, color: const Color(0xFF25272B)))]),
    );
  }

  Widget _selectorVista(String vista) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFB6BCC7))),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: vista,
          isExpanded: true,
          style: GoogleFonts.poppins(fontSize: 13, color: const Color(0xFF1A1A1A)),
          items: const [
            DropdownMenuItem(value: 'filtrados', child: Text('Productos filtrados')),
            DropdownMenuItem(value: 'todos', child: Text('Mostrar todos')),
            DropdownMenuItem(value: 'bajo', child: Text('Bajo existencia')),
          ],
          onChanged: (v) {
            if (v == null) return;
            ref.read(inventarioVistaProvider.notifier).actualizar(v);
          },
        ),
      ),
    );
  }

  Widget _buscador(String busqueda) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFB6BCC7))),
      child: Row(
        children: [
          Icon(Icons.search, size: 20, color: Colors.grey.shade400),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _busquedaController,
              autofocus: true,
              style: GoogleFonts.poppins(fontSize: 13),
              decoration: InputDecoration(hintText: 'Buscar o escanear código de barras...', hintStyle: GoogleFonts.poppins(fontSize: 12.5, color: Colors.grey.shade400), border: InputBorder.none, isDense: true),
              onSubmitted: (_) => _buscar(),
            ),
          ),
          if (busqueda.isNotEmpty) IconButton(tooltip: 'Limpiar', icon: const Icon(Icons.close, size: 18), onPressed: _limpiarBusqueda),
          IconButton(tooltip: 'Escanear código de barras', icon: const Icon(Icons.qr_code_scanner, size: 20), onPressed: _escanear),
          IconButton(tooltip: 'Buscar', icon: const Icon(Icons.arrow_forward, size: 18), onPressed: _buscar),
        ],
      ),
    );
  }

  Widget _selectorCategoria(List<dynamic> categoriasLista) {
    final ordenadas = [...categoriasLista]..sort((a, b) => (a.descripcion as String).compareTo(b.descripcion as String));
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFB6BCC7))),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          value: _categoriaFiltro,
          isExpanded: true,
          isDense: true,
          hint: Text('Todas las categorías', style: GoogleFonts.poppins(fontSize: 12.5, color: Colors.grey.shade600)),
          icon: const Icon(Icons.expand_more, size: 18),
          items: [
            DropdownMenuItem<String?>(value: null, child: Text('Todas las categorías', style: GoogleFonts.poppins(fontSize: 12.5))),
            for (final c in ordenadas)
              DropdownMenuItem<String?>(value: c.id as String, child: Text(c.descripcion as String, style: GoogleFonts.poppins(fontSize: 12.5))),
          ],
          onChanged: (valor) {
            setState(() => _categoriaFiltro = valor);
            if (_seBusco) _buscar();
          },
        ),
      ),
    );
  }
}