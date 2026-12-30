import 'texto_utils.dart';

final _separadores = RegExp(r'[^a-z0-9]+');
final _soloDigitos = RegExp(r'^[0-9]+$');
final _soloLetras = RegExp(r'^[a-z]+$');

/// Palabras que distinguen un modelo de otro: junto a otras palabras tienen
/// que aparecer enteras ("pro" no es "protector").
const _variantes = {'pro', 'max', 'plus', 'mini', 'ultra', 'air', 'lite', 'fe', 'se'};

bool _esDigito(String texto, int i) {
  final unidad = texto.codeUnitAt(i);
  return unidad >= 0x30 && unidad <= 0x39;
}

List<String> _trozos(String texto) => normalizarTexto(texto).split(_separadores).where((t) => t.isNotEmpty).toList();

/// Búsqueda de productos por nombre/descripción y código. El código se compara
/// aparte y solo con algo que parezca un código: mezclado con el nombre, "pro"
/// calzaba con el prefijo "PROD-" y "18" con cualquier código que lo tuviera
/// adentro. Si se busca "pro" sin "max", los Pro Max solo salen cuando no hay
/// ningún otro resultado.
List<T> filtrarProductos<T>(
  List<T> lista,
  String consulta, {
  required String Function(T) texto,
  required List<String> Function(T) codigos,
}) {
  final partes = normalizarTexto(consulta).split(RegExp(r'\s+')).map(_trozos).where((p) => p.isNotEmpty).toList();
  if (partes.isEmpty) return consulta.trim().isEmpty ? lista : [];

  final palabrasConsulta = partes.expand((p) => p).toList();
  final sinMax = palabrasConsulta.any((p) => _calza(p, 'pro', false)) && !palabrasConsulta.any((p) => p.startsWith('max') || p.endsWith('promax'));
  final unica = partes.length == 1;

  final resultado = <T>[];
  final soloMax = <T>[];
  for (final item in lista) {
    final palabras = _trozos(texto(item));
    final codigosItem = codigos(item).map((c) => _trozos(c).join()).where((c) => c.isNotEmpty).toList();
    final coincide = partes.every((parte) {
      final junto = parte.join();
      return _coincideCodigo(codigosItem, junto, unica) ||
          _coincidePalabra(palabras, junto, unica) ||
          (parte.length > 1 && parte.every((p) => _coincidePalabra(palabras, p, false)));
    });
    if (!coincide) continue;
    (sinMax && _soloEsProMax(palabras) ? soloMax : resultado).add(item);
  }
  return resultado.isNotEmpty ? resultado : soloMax;
}

bool _coincideCodigo(List<String> codigos, String buscado, bool unica) {
  if (unica && codigos.contains(buscado)) return true;
  if (_soloLetras.hasMatch(buscado)) return false;
  if (_soloDigitos.hasMatch(buscado)) {
    return buscado.length >= (unica ? 4 : 6) && codigos.any((c) => c.contains(buscado));
  }
  return buscado.length >= 4 && codigos.any((c) => c.startsWith(buscado));
}

bool _coincidePalabra(List<String> palabras, String buscado, bool unica) {
  for (var i = 0; i < palabras.length; i++) {
    if (_calza(palabras[i], buscado, unica)) return true;
    // "256gb" con "256 GB", "promax" con "PRO MAX".
    var junto = palabras[i];
    for (var j = i + 1; j < palabras.length && j <= i + 2; j++) {
      junto += palabras[j];
      if (junto == buscado) return true;
    }
  }
  return false;
}

bool _calza(String palabra, String buscado, bool unica) {
  if (palabra == buscado) return true;
  if (!unica && _variantes.contains(buscado)) return _calzaVariante(palabra, buscado);

  final esNumero = _soloDigitos.hasMatch(buscado);
  if (esNumero && buscado.length >= 4) return palabra.contains(buscado);

  if (_soloLetras.hasMatch(buscado)) {
    if (buscado.length > 3) {
      if (palabra.contains(buscado)) return true;
      if (buscado.length == 4) return false;
      final tolerancia = buscado.length <= 7 ? 1 : 2;
      if ((palabra.length - buscado.length).abs() > tolerancia) return false;
      return distanciaLevenshtein(palabra, buscado) <= tolerancia;
    }
    if (buscado.length == 1 && !unica) return false;
    for (var i = palabra.indexOf(buscado); i >= 0; i = palabra.indexOf(buscado, i + 1)) {
      if (i == 0 || _esDigito(palabra, i - 1)) return true;
    }
    return false;
  }

  // Un número tiene que estar completo: "18" calza con "18pro", no con "185".
  for (var i = palabra.indexOf(buscado); i >= 0; i = palabra.indexOf(buscado, i + 1)) {
    final fin = i + buscado.length;
    final cortaAntes = i > 0 && _esDigito(buscado, 0) && _esDigito(palabra, i - 1);
    final cortaDespues = fin < palabra.length && _esDigito(buscado, buscado.length - 1) && _esDigito(palabra, fin);
    if (!cortaAntes && !cortaDespues) return true;
  }
  return false;
}

bool _calzaVariante(String palabra, String variante) {
  if (palabra == 'promax') return variante == 'pro' || variante == 'max';
  // "18pro", "s24ultra", "18promax": la variante pegada al número de modelo.
  final letras = palabra.replaceFirst(RegExp(r'^[a-z]*[0-9]+'), '');
  if (letras == palabra) return false;
  return letras == variante || (letras == 'promax' && (variante == 'pro' || variante == 'max'));
}

/// Todas las veces que dice "pro" es "pro max". Un accesorio "18 PRO / 18 PRO
/// MAX" no cuenta, porque también sirve para el Pro.
bool _soloEsProMax(List<String> palabras) {
  var hayMax = false;
  for (var i = 0; i < palabras.length; i++) {
    if (palabras[i].endsWith('promax')) {
      hayMax = true;
    } else if (_calza(palabras[i], 'pro', false)) {
      if (i + 1 >= palabras.length || !palabras[i + 1].startsWith('max')) return false;
      hayMax = true;
    }
  }
  return hayMax;
}
