// Copies the APKs of `flutter build apk --split-per-abi --release` into dist/
// with names that say what they are:
//
//   zajel-v<version>-<abi>.apk               signed with the release key
//   zajel-v<version>-<abi>-debugsigned.apk   no android/key.properties: debug key
//
// Run from the project folder:  dart run tool/dist_apks.dart
//
// Why split per ABI: a build for one target platform still packs the 32-bit
// and x86 copies of some plugin libraries (without Flutter's own engine next
// to them), and a device of that kind then fails to start the app. Each split
// APK holds one ABI, complete.
import 'dart:io';

void main() {
  final pubspec = File('pubspec.yaml').readAsStringSync();
  final version = RegExp(r'^version:\s*([^\s+]+)', multiLine: true).firstMatch(pubspec)?.group(1);
  if (version == null) {
    stderr.writeln('No version in pubspec.yaml');
    exit(1);
  }
  final signed = File('android/key.properties').existsSync();
  final built = Directory('build/app/outputs/flutter-apk');
  if (!built.existsSync()) {
    stderr.writeln('Nothing built. First run: flutter build apk --split-per-abi --release');
    exit(1);
  }
  final pattern = RegExp(r'^app-(.+)-release\.apk$');
  final dist = Directory('dist')..createSync(recursive: true);
  var copied = 0;
  for (final file in built.listSync().whereType<File>()) {
    final name = file.uri.pathSegments.last;
    final abi = pattern.firstMatch(name)?.group(1);
    if (abi == null) continue; // the fat app-release.apk, if any, is not shipped
    final target = 'zajel-v$version-$abi${signed ? '' : '-debugsigned'}.apk';
    file.copySync('${dist.path}/$target');
    stdout.writeln('${dist.path}/$target  (${(file.lengthSync() / 1048576).toStringAsFixed(1)} MB)');
    copied++;
  }
  if (copied == 0) {
    stderr.writeln('No split APKs found. Build with --split-per-abi.');
    exit(1);
  }
}
