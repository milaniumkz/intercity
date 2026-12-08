import 'dart:convert';

const passwordMinLength = 6;
const passwordLengthMessage =
    'Пароль должен содержать не менее 6 символов и не более 72 байт';

bool isValidNewPassword(String password) =>
    password.runes.length >= passwordMinLength &&
    utf8.encode(password).length <= 72;
