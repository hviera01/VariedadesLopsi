import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../data/producto_model.dart';
import '../../data/producto_export_service.dart';
import '../../providers/productos_provider.dart';
import '../../../categorias/providers/categorias_provider.dart';
import '../../../negocio/providers/negocio_provider.dart';
import '../../../../core/widgets/barcode_scanner_screen.dart';
import '../../../../core/widgets/reintentar_dialog.dart';
import '../../../../core/widgets/pdf_preview_dialog.dart';
import '../../../../core/services/firebase_storage_service.dart';
import '../../../../core/widgets/imagen_producto_network.dart';
import '../../../../core/widgets/exito_transaccion_overlay.dart';
import '../../../../core/utils/foto_producto.dart';

class ProductoFormDialog extends ConsumerStatefulWidget {
  final ProductoModel? producto;

  const ProductoFormDialog({super.key, this.producto});

  @override
  ConsumerState<ProductoFormDialog> createState() => _ProductoFormDialogState();
}

class _ProductoFormDialogState extends ConsumerState<ProductoFormDialog> {
  final _codigoController = TextEditingController();
  final _codigoBarrasController = TextEditingController();
  final _nombreController = TextEditingController();
  final _descripcionController = TextEditingController();
  final _stockController = TextEditingController(text: '0');
  final _precioCompraController = TextEditingController(text: '0');
  final _precioVentaController = TextEditingController(text: '0');
  final _precioVenta2Controller = TextEditingController();
  final _precioVenta3Controller = TextEditingController();
  final _precioPuntosController = TextEditingController();
  // Sin `autofocus`: en Windows, pedir el foco durante el primer build (que
  // es lo que hace `autofocus`) compite con la animación de apertura del
  // Dialog y se pierde la primera tecla que se escribe. Pidiéndolo a mano
  // después del primer frame (mismo mecanismo ya usado en
  // registrar_venta_screen para este problema) el foco queda firme antes de
  // que llegue cualquier tecla.
  final _focusNombre = FocusNode();

  String? _idCategoria;
  bool _activo = true;
  bool _mostrarNivelesExtra = false;
  bool _guardando = false;
  String? _error;

  // Foto del producto: se sube a Storage apenas se elige (no recién al
  // guardar), así el usuario ve enseguida si la subida falló en vez de
  // enterarse hasta el final. _imagenUrl es lo que se manda a crear/
  // actualizar; _imagenPreviewBytes es la vista previa local mientras sube
  // (o si la subida falló y no hay URL todavía).
  String _imagenUrl = '';
  Uint8List? _imagenPreviewBytes;
  bool _subiendoImagen = false;

  @override
  void initState() {
    super.initState();
    final p = widget.producto;
    if (p != null) {
      _codigoController.text = p.codigo;
      _codigoBarrasController.text = p.codigoBarras;
      _nombreController.text = p.nombre;
      _descripcionController.text = p.descripcion;
      _stockController.text = p.stock.toString();
      _precioCompraController.text = p.precioCompra.toString();
      _precioVentaController.text = p.precioVenta.toString();
      if (p.precioVenta2 > 0) _precioVenta2Controller.text = p.precioVenta2.toString();
      if (p.precioVenta3 > 0) _precioVenta3Controller.text = p.precioVenta3.toString();
      if (p.precioPuntos > 0) _precioPuntosController.text = p.precioPuntos.toString();
      _mostrarNivelesExtra = p.precioVenta2 > 0 || p.precioVenta3 > 0 || p.precioPuntos > 0;
      _idCategoria = p.idCategoria;
      _activo = p.estado;
      _imagenUrl = p.imagenUrl;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNombre.requestFocus();
    });
  }

  Future<void> _elegirImagen() async {
    final resultado = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'], withData: true);
    if (resultado == null || resultado.files.isEmpty || !mounted) return;
    final archivo = resultado.files.first;
    final bytesOriginales = archivo.bytes;
    if (bytesOriginales == null) return;
    setState(() => _subiendoImagen = true);
    try {
      final foto = await prepararFotoProducto(bytesOriginales, archivo.extension ?? 'jpg');
      if (!mounted) return;
      setState(() => _imagenPreviewBytes = foto.bytes);
      final url = await FirebaseStorageService().subirImagenProducto(foto.bytes, foto.extension);
      if (!mounted) return;
      setState(() {
        _imagenUrl = url;
        _subiendoImagen = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _imagenPreviewBytes = null;
        _subiendoImagen = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No se pudo subir la foto, probá de nuevo')));
    }
  }

  void _quitarImagen() {
    setState(() {
      _imagenUrl = '';
      _imagenPreviewBytes = null;
    });
  }

  @override
  void dispose() {
    _codigoController.dispose();
    _codigoBarrasController.dispose();
    _nombreController.dispose();
    _descripcionController.dispose();
    _stockController.dispose();
    _precioCompraController.dispose();
    _precioVentaController.dispose();
    _precioVenta2Controller.dispose();
    _precioVenta3Controller.dispose();
    _precioPuntosController.dispose();
    _focusNombre.dispose();
    super.dispose();
  }

  double _parseDouble(String texto) {
    return double.tryParse(texto.replaceAll(',', '').trim()) ?? 0;
  }

  /// Igual que el sistema viejo: al crear un producto nuevo (no al editar),
  /// pregunta si se desea imprimir el código de barras y, si acepta, cuántas
  /// etiquetas.
  Future<void> _preguntarImprimirCodigoBarras(ProductoModel producto) async {
    final quiereImprimir = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Imprimir Código de Barras', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        content: Text('¿Desea imprimir código de barras para este producto?', style: GoogleFonts.poppins(fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('No', style: GoogleFonts.poppins())),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0F1B3D)),
            onPressed: () => Navigator.pop(context, true),
            child: Text('Sí', style: GoogleFonts.poppins()),
          ),
        ],
      ),
    );
    if (quiereImprimir != true || !mounted) return;

    final cantidadController = TextEditingController(text: '1');
    final cantidad = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Cantidad a imprimir', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        content: TextField(
          controller: cantidadController,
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
            onPressed: () => Navigator.pop(context, int.tryParse(cantidadController.text.trim())),
            child: Text('Aceptar', style: GoogleFonts.poppins()),
          ),
        ],
      ),
    );
    if (cantidad == null || cantidad <= 0 || !mounted) return;

    final negocio = await ref.read(negocioRepositoryProvider).obtenerNegocioActual();
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => PdfPreviewDialog(
        titulo: 'Código de barras · ${producto.nombre}',
        nombreArchivo: 'codigo_${producto.codigo}.pdf',
        generarPdf: () => ProductoExportService().generarPdfCodigoBarras(producto, negocio, cantidad: cantidad),
      ),
    );
  }

  Future<void> _guardar() async {
    final nombre = _nombreController.text.trim();
    if (nombre.isEmpty) {
      setState(() => _error = 'El nombre es obligatorio');
      return;
    }
    if (_idCategoria == null) {
      setState(() => _error = 'Seleccioná una categoría');
      return;
    }
    setState(() {
      _guardando = true;
      _error = null;
    });
    final repo = ref.read(productoRepositoryProvider);
    if (widget.producto == null) {
      final creado = await ejecutarConReintento(
        context,
        () => repo
            .crear(
              codigo: _codigoController.text,
              codigoBarras: _codigoBarrasController.text,
              nombre: nombre,
              descripcion: _descripcionController.text,
              idCategoria: _idCategoria!,
              stock: _parseDouble(_stockController.text),
              precioCompra: _parseDouble(_precioCompraController.text),
              precioVenta: _parseDouble(_precioVentaController.text),
              precioVenta2: _parseDouble(_precioVenta2Controller.text),
              precioVenta3: _parseDouble(_precioVenta3Controller.text),
              precioPuntos: _parseDouble(_precioPuntosController.text),
              estado: _activo,
              imagenUrl: _imagenUrl,
            )
            .timeout(const Duration(seconds: 12)),
      );
      if (!mounted) return;
      if (creado == null) {
        setState(() => _guardando = false);
        return;
      }
      await _preguntarImprimirCodigoBarras(creado);
      if (!mounted) return;
      mostrarExitoTransaccion(context);
      Navigator.pop(context, creado);
      return;
    }

    final ok = await ejecutarConReintento<bool>(
      context,
      () async {
        await repo
            .actualizar(
              id: widget.producto!.id,
              codigo: _codigoController.text,
              codigoBarras: _codigoBarrasController.text,
              nombre: nombre,
              descripcion: _descripcionController.text,
              idCategoria: _idCategoria!,
              precioCompra: _parseDouble(_precioCompraController.text),
              precioVenta: _parseDouble(_precioVentaController.text),
              precioVenta2: _parseDouble(_precioVenta2Controller.text),
              precioVenta3: _parseDouble(_precioVenta3Controller.text),
              precioPuntos: _parseDouble(_precioPuntosController.text),
              estado: _activo,
              imagenUrl: _imagenUrl,
            )
            .timeout(const Duration(seconds: 12));
        return true;
      },
    );
    if (!mounted) return;
    if (ok != true) {
      setState(() => _guardando = false);
      return;
    }
    mostrarExitoTransaccion(context);
    Navigator.pop(context);
  }

  Future<void> _eliminar() async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Eliminar producto', style: GoogleFonts.poppins(fontWeight: FontWeight.w700)),
        content: Text('¿Seguro que querés eliminar este producto?', style: GoogleFonts.poppins(fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancelar', style: GoogleFonts.poppins())),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0F1B3D)),
            onPressed: () => Navigator.pop(context, true),
            child: Text('Eliminar', style: GoogleFonts.poppins()),
          ),
        ],
      ),
    );
    if (confirmar != true || !mounted) return;
    setState(() => _guardando = true);
    final ok = await ejecutarConReintento<bool>(context, () async {
      await ref.read(productoRepositoryProvider).eliminar(widget.producto!.id).timeout(const Duration(seconds: 12));
      return true;
    });
    if (!mounted) return;
    if (ok == true) {
      mostrarExitoTransaccion(context);
      Navigator.pop(context);
    } else {
      setState(() => _guardando = false);
    }
  }

  InputDecoration _decoracion(String label) {
    return InputDecoration(
      labelText: label,
      labelStyle: GoogleFonts.poppins(fontSize: 13),
      filled: true,
      fillColor: const Color(0xFFE8EAF0),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editando = widget.producto != null;
    final categoriasAsync = ref.watch(categoriasStreamProvider);
    final tamano = MediaQuery.of(context).size;
    final esMovil = tamano.width < 540;
    final anchoDialog = esMovil ? tamano.width - 48 : 480.0;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: Container(
        width: anchoDialog,
        constraints: const BoxConstraints(maxHeight: 640),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 24, 20, 0),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F1B3D).withOpacity(0.1),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.inventory_2_outlined, color: Color(0xFF0F1B3D)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      editando ? 'Editar Producto' : 'Nuevo Producto',
                      style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w700, color: const Color(0xFF1A1A1A)),
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.close, size: 20), onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(28, 20, 28, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(child: _selectorImagen()),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _codigoController,
                            style: GoogleFonts.poppins(fontSize: 14),
                            decoration: _decoracion('Código (opcional)'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: _codigoBarrasController,
                            style: GoogleFonts.poppins(fontSize: 14),
                            decoration: _decoracion('Código de barras').copyWith(
                              suffixIcon: IconButton(
                                tooltip: 'Escanear',
                                icon: const Icon(Icons.qr_code_scanner, size: 20),
                                onPressed: () async {
                                  final codigo = await escanearCodigoBarras(context);
                                  if (codigo == null || codigo.isEmpty || !mounted) return;
                                  setState(() => _codigoBarrasController.text = codigo);
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _nombreController,
                      focusNode: _focusNombre,
                      style: GoogleFonts.poppins(fontSize: 14),
                      decoration: _decoracion('Nombre'),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _descripcionController,
                      maxLines: 2,
                      style: GoogleFonts.poppins(fontSize: 14),
                      decoration: _decoracion('Descripción (opcional)'),
                    ),
                    const SizedBox(height: 14),
                    categoriasAsync.when(
                      data: (categorias) {
                        return DropdownButtonFormField<String>(
                          value: _idCategoria,
                          decoration: _decoracion('Categoría'),
                          style: GoogleFonts.poppins(fontSize: 14, color: const Color(0xFF1A1A1A)),
                          items: categorias.map((c) {
                            return DropdownMenuItem(value: c.id, child: Text(c.descripcion));
                          }).toList(),
                          onChanged: (v) => setState(() => _idCategoria = v),
                        );
                      },
                      loading: () => const LinearProgressIndicator(),
                      error: (e, st) => Text('Error cargando categorías', style: GoogleFonts.poppins(color: Colors.red, fontSize: 12)),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _stockController,
                            enabled: !editando,
                            keyboardType: TextInputType.number,
                            style: GoogleFonts.poppins(fontSize: 14),
                            decoration: _decoracion(editando ? 'Existencia (ajustar abajo)' : 'Existencia inicial'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: _precioCompraController,
                            keyboardType: TextInputType.number,
                            style: GoogleFonts.poppins(fontSize: 14),
                            decoration: _decoracion('Precio Compra'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _precioVentaController,
                      keyboardType: TextInputType.number,
                      style: GoogleFonts.poppins(fontSize: 14),
                      decoration: _decoracion('Precio Venta'),
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () => setState(() => _mostrarNivelesExtra = !_mostrarNivelesExtra),
                      child: Row(
                        children: [
                          Icon(_mostrarNivelesExtra ? Icons.remove_circle_outline : Icons.add_circle_outline, size: 18, color: const Color(0xFF0F1B3D)),
                          const SizedBox(width: 8),
                          Text('Niveles de precio adicionales', style: GoogleFonts.poppins(fontSize: 12.5, color: const Color(0xFF0F1B3D), fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                    if (_mostrarNivelesExtra) ...[
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _precioVenta2Controller,
                              keyboardType: TextInputType.number,
                              style: GoogleFonts.poppins(fontSize: 14),
                              decoration: _decoracion('Precio Venta 2'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _precioVenta3Controller,
                              keyboardType: TextInputType.number,
                              style: GoogleFonts.poppins(fontSize: 14),
                              decoration: _decoracion('Precio Venta 3'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _precioPuntosController,
                        keyboardType: TextInputType.number,
                        style: GoogleFonts.poppins(fontSize: 14),
                        decoration: _decoracion('Precio en puntos (para Canje)'),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE8EAF0),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Text('Estado', style: GoogleFonts.poppins(fontSize: 13, color: Colors.grey.shade700)),
                          const Spacer(),
                          Text(
                            _activo ? 'Activo' : 'Inactivo',
                            style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w600, color: _activo ? const Color(0xFF16A34A) : Colors.grey.shade500),
                          ),
                          Switch(value: _activo, activeColor: const Color(0xFF16A34A), onChanged: (v) => setState(() => _activo = v)),
                        ],
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.red.shade200),
                        ),
                        child: Text(_error!, style: GoogleFonts.poppins(color: Colors.red.shade700, fontSize: 12)),
                      ),
                    ],
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 12, 28, 24),
              child: Row(
                children: [
                  if (editando)
                    IconButton(
                      onPressed: _guardando ? null : _eliminar,
                      icon: const Icon(Icons.delete_outline, color: Color(0xFF0F1B3D)),
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xFF0F1B3D).withOpacity(0.08),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: _guardando ? null : () => Navigator.pop(context),
                    child: Text('Cancelar', style: GoogleFonts.poppins(color: Colors.grey.shade700)),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _guardando ? null : _guardar,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF0F1B3D),
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: _guardando
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.2))
                        : Text('Guardar', style: GoogleFonts.poppins(fontWeight: FontWeight.w600, color: Colors.white)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _selectorImagen() {
    const lado = 96.0;
    Widget contenido;
    if (_imagenPreviewBytes != null) {
      contenido = Image.memory(_imagenPreviewBytes!, width: lado, height: lado, fit: BoxFit.cover);
    } else if (_imagenUrl.isNotEmpty) {
      contenido = ImagenProductoNetwork(url: _imagenUrl, width: lado, height: lado);
    } else {
      contenido = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.add_a_photo_outlined, color: Colors.grey.shade400, size: 26),
          const SizedBox(height: 4),
          Text('Foto', style: GoogleFonts.poppins(fontSize: 10.5, color: Colors.grey.shade500)),
        ],
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        InkWell(
          onTap: _subiendoImagen ? null : _elegirImagen,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            width: lado,
            height: lado,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFE8EAF0),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFB6BCC7)),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: _subiendoImagen
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(color: Color(0xFF0F1B3D), strokeWidth: 2.2))
                  : contenido,
            ),
          ),
        ),
        if (!_subiendoImagen && (_imagenUrl.isNotEmpty || _imagenPreviewBytes != null))
          Positioned(
            top: -8,
            right: -8,
            child: InkWell(
              onTap: _quitarImagen,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(color: Color(0xFF0F1B3D), shape: BoxShape.circle),
                child: const Icon(Icons.close, size: 14, color: Colors.white),
              ),
            ),
          ),
      ],
    );
  }
}