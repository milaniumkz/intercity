import 'package:flutter/material.dart';
import '../../auth/screens/login_screen.dart';

class LoginPage extends StatelessWidget {
  const LoginPage({super.key, this.driverEnrollment = false});
  final bool driverEnrollment;

  @override
  Widget build(BuildContext context) =>
      LoginScreen(driverEnrollment: driverEnrollment);
}
