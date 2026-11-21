import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'foto_producto_stub.dart'
    if (dart.library.js_interop) 'foto_producto_web.dart'
    as impl;

const ladoMaximoFotoProducto = 1600;
const calidadFotoProducto = 85;

class FotoPreparada {
  final Uint8List bytes;
  final String extension;
  const FotoPreparada(this.bytes, this.extension);
}

Future<FotoPreparada> prepararFotoProducto(
  Uint8List original,
  String extensionOriginal,
) async {
  final ext = extensionOriginal.toLowerCase() == 'jpeg'
      ? 'jpg'
      : extensionOriginal.toLowerCase();
  try {
    final Uint8List? resultado = kIsWeb
        ? await impl.reducirFotoEnNavegador(
            original,
            ladoMaximoFotoProducto,
            calidadFotoProducto / 100,
          )
        : await compute(_reducirFotoNativo, original);
    if (resultado != null &&
        resultado.isNotEmpty &&
        (resultado.length < original.length || ext != 'jpg')) {
      return FotoPreparada(resultado, 'jpg');
    }
  } catch (_) {}
  return FotoPreparada(original, ext.isEmpty ? 'jpg' : ext);
}

Uint8List? _reducirFotoNativo(Uint8List bytes) {
  final decodificada = img.decodeImage(bytes);
  if (decodificada == null) return null;
  var imagen = img.bakeOrientation(decodificada);
  final mayor = imagen.width > imagen.height ? imagen.width : imagen.height;
  if (mayor > ladoMaximoFotoProducto) {
    imagen = img.copyResize(
      imagen,
      width: imagen.width >= imagen.height ? ladoMaximoFotoProducto : null,
      height: imagen.height > imagen.width ? ladoMaximoFotoProducto : null,
      interpolation: img.Interpolation.average,
    );
  }
  if (imagen.hasAlpha) {
    final fondo = img.Image(width: imagen.width, height: imagen.height)
      ..clear(img.ColorRgb8(255, 255, 255));
    imagen = img.compositeImage(fondo, imagen);
  }
  return Uint8List.fromList(
    img.encodeJpg(imagen, quality: calidadFotoProducto),
  );
}
