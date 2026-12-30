import 'package:flutter_test/flutter_test.dart';
import 'package:sistema_ventas/core/utils/busqueda_productos.dart';

typedef P = (String, String);

const catalogo = <P>[
  ('PROD-65465185', 'IPHONE 17 PRO MAX 256GB SIN CAJA INSTA SHOP'),
  ('PROD-84274784', 'IPHONE 18 PRO MAX 256GB NUEVOS DRAPI INC'),
  ('PROD-71267020', 'IPHONE 18 PRO 512GB COLOR BURGUNDY PERMUTA DRA'),
  ('PROD-98189244', 'IPHONE 13 NORMAL 512GB B2B MOBILE'),
  ('PROD-81802711', 'IPHONE 15 PRO MAX 512GB'),
  ('PROD-10000001', 'PROTECTOR IPHONE 18'),
  ('PROD-10000002', 'ESTUCHE IPHONE 18 PRO / 18 PRO MAX'),
  ('PROD-10000003', 'SAMSUNG S24 ULTRA 256 GB'),
  ('PROD-10000004', 'CABLE TIPO-C 1M'),
  ('PROD-10000005', 'REXONA CLINICAL'),
  ('7421234567890', 'CARGADOR SAMSUNG 25W'),
];

List<String> buscar(String q, [List<P> lista = catalogo]) =>
    filtrarProductos<P>(lista, q, texto: (p) => p.$2, codigos: (p) => [p.$1]).map((p) => p.$2).toList();

void main() {
  test('iphone 18 pro no trae otros modelos ni Pro Max', () {
    expect(buscar('iphone 18 pro'), [catalogo[2].$2, catalogo[6].$2]);
    expect(buscar('iphone 18pro'), [catalogo[2].$2, catalogo[6].$2]);
  });

  test('pro max', () {
    expect(buscar('iphone 18 pro max'), [catalogo[1].$2, catalogo[6].$2]);
    expect(buscar('iphone 18 promax'), [catalogo[1].$2, catalogo[6].$2]);
  });

  test('si solo hay Pro Max, los muestra', () {
    expect(buscar('iphone 17 pro'), [catalogo[0].$2]);
  });

  test('modelo sin variante trae todos los de ese modelo', () {
    expect(buscar('iphone 18').length, 4);
  });

  test('sigue tolerando errores, orden y texto parcial', () {
    expect(buscar('18 ihpone pro burgundi'), isEmpty);
    expect(buscar('pro 18 iphne burgundi'), [catalogo[2].$2]);
    expect(buscar('carga sam'), [catalogo[10].$2]);
    expect(buscar('s24 256gb'), [catalogo[7].$2]);
    expect(buscar('s 24'), isEmpty);
    expect(buscar('tipo c'), [catalogo[8].$2]);
    expect(buscar('tipo-c'), [catalogo[8].$2]);
    expect(buscar('rexona'), [catalogo[9].$2]);
  });

  test('codigos', () {
    expect(buscar('PROD-71267020'), [catalogo[2].$2]);
    expect(buscar('71267'), [catalogo[2].$2]);
    expect(buscar('7421234567890'), [catalogo[10].$2]);
    expect(buscar('prod-712'), [catalogo[2].$2]);
  });

  test('vacio devuelve todo', () => expect(buscar('  ').length, catalogo.length));
}
