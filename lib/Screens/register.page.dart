import 'package:material_ui/material_ui.dart';

import '../services/auth_service.dart';
import 'login.page.dart';

class RegisterPage extends StatelessWidget {
  const RegisterPage({super.key, required this.auth, required this.showLogin});
  final AuthService auth;
  final VoidCallback showLogin;

  @override
  Widget build(BuildContext context) =>
      AuthForm(auth: auth, toggle: showLogin, register: true);
}
