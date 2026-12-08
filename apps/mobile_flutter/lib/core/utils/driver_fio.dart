const driverFioRequired =
    'Укажите фамилию, имя и отчество как в удостоверении личности';

final _fioPart = RegExp(r"^\p{L}[\p{L}\p{M}'’\-]*$", unicode: true);

bool hasFullDriverFio(String value) {
  final fio = value.trim().replaceAll(RegExp(r'\s+'), ' ');
  final parts = fio.split(' ');
  return fio.length <= 100 &&
      parts.length >= 3 &&
      parts.length <= 8 &&
      parts.every(_fioPart.hasMatch);
}
