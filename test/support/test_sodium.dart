import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:sayso_app/services/crypto/crypto_service.dart';
import 'package:sodium/sodium_sumo.dart' as vm;

Future<vm.SodiumSumo> initializeTestSodium() async {
  final sodium = await loadTestSodium();
  CryptoService.useTestSodium(sodium);
  return sodium;
}

Future<vm.SodiumSumo> loadTestSodium() async {
  final config = File('.dart_tool/package_config.json').absolute;
  final packages = jsonDecode(await config.readAsString())['packages'] as List;
  final root = packages.firstWhere(
    (p) => p['name'] == 'sodium_libs',
  )['rootUri'];
  final package = config.uri.resolve('$root/');
  return vm.SodiumSumoInit.init(
    () => DynamicLibrary.open(
      Platform.isWindows
          ? package
                .resolve('windows/lib/Release/v143/libsodium.dll')
                .toFilePath()
          : Platform.isMacOS
          ? 'libsodium.dylib'
          : 'libsodium.so',
    ),
  );
}
