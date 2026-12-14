import 'package:dio/dio.dart';

bool isPlatformTransportFailure(Object? error) => false;

void configurePlatformApiAdapter(Dio dio) {}

Dio? createPlatformLoginFallback() => Dio();
