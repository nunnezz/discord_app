import 'package:material_ui/material_ui.dart';
import '../models/models.dart';
import '../services/auth_service.dart';

class _C {
  static const darkest = Color(0xFF080B14);
  static const bg = Color(0xFF111827);
  static const accent = Color(0xFF818CF8);
  static const textMuted = Color(0xFF94A3B8);
  static const textHeader = Color(0xFFF1F5F9);
  static const border = Color(0xFF263247);
  static const error = Color(0xFFFB7185);
}

/// Mesma tela de "Entrar / Criar Conta" de antes — a única mudança real
/// é QUEM valida o usuário/senha: agora é o AuthService (Supabase Auth),
/// não mais um Map local em memória. Você não precisa mais fazer nada
/// manualmente após o sucesso: o AuthGate (que escuta
/// `onAuthStateChange`) já troca de tela sozinho.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _displayNameController = TextEditingController();

  bool _isCreatingAccount = false;
  bool _obscurePassword = true;
  bool _isSubmitting = false;
  String? _errorMessage;

  static const int _minPasswordLength = 6;

  // Regex simples de formato de e-mail: algo@algo.algo — suficiente para
  // validação de UI; a validação "de verdade" (e-mail existe de fato)
  // continua sendo feita pelo próprio Supabase Auth.
  static final RegExp _emailRegex = RegExp(r'^[\w.+-]+@[\w-]+\.[a-zA-Z]{2,}$');

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  void _toggleMode() {
    setState(() {
      _isCreatingAccount = !_isCreatingAccount;
      _errorMessage = null;
    });
  }

  InputDecoration _inputDecoration({
    required String label,
    required IconData icon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, size: 20),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: const Color(0xFF0B1220),
      labelStyle: const TextStyle(color: _C.textMuted),
      prefixIconColor: _C.textMuted,
      suffixIconColor: _C.textMuted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _C.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _C.accent, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _C.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _C.error, width: 1.5),
      ),
    );
  }

  Future<void> _resendConfirmation(String email) async {
    final error = await AuthService.resendConfirmationEmail(email);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error ??
            'E-mail de confirmação reenviado! Confira sua caixa de entrada.'),
      ),
    );
  }

  Future<void> _submit() async {
    setState(() => _errorMessage = null);

    final isFormValid = _formKey.currentState?.validate() ?? false;
    if (!isFormValid) return;

    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final displayName = _displayNameController.text.trim();

    if (password.length < _minPasswordLength) {
      setState(() => _errorMessage =
          'A senha deve ter no mínimo $_minPasswordLength caracteres.');
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final AuthResult result = _isCreatingAccount
          ? await AuthService.signUp(
              email: email,
              password: password,
              displayName: displayName,
            )
          : await AuthService.signIn(email: email, password: password);

      if (!mounted) return;

      if (!result.success) {
        // Erro: mostra tanto no card vermelho quanto num SnackBar, para
        // garantir que o usuário perceba mesmo que role a tela. Se for
        // especificamente o erro de link expirado, o SnackBar ganha um
        // botão de ação para reenviar o e-mail na hora.
        setState(() => _errorMessage = result.message);
        final bool isExpiredLink =
            result.message?.toLowerCase().contains('link de confirmação') ??
                false;

        if (result.message != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(result.message!),
              duration: const Duration(seconds: 6),
              action: isExpiredLink
                  ? SnackBarAction(
                      label: 'Reenviar e-mail',
                      onPressed: () => _resendConfirmation(email),
                    )
                  : null,
            ),
          );
        }
        return;
      }

      // Sucesso, mas com uma mensagem para o usuário (ex: "verifique seu
      // e-mail") — não há sessão criada, então o AuthGate NÃO vai trocar
      // de tela sozinho. Se não avisássemos aqui, o usuário ficaria
      // olhando pro formulário sem entender por que nada aconteceu.
      if (result.message != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(result.message!),
              duration: const Duration(seconds: 5)),
        );
      }

      // Sucesso completo (com sessão): não precisa fazer mais nada aqui
      // — o StreamBuilder do AuthGate detecta a nova sessão e troca de
      // tela sozinho.
    } catch (e) {
      // Rede de segurança final: mesmo que AuthService algum dia mude e
      // volte a deixar uma exceção escapar, ela é pega aqui — o loading
      // nunca fica preso esperando um retorno que não vem.
      if (mounted) {
        setState(() => _errorMessage = 'Erro inesperado: $e');
      }
    } finally {
      // `finally` garante que isto roda em QUALQUER caminho de saída da
      // função acima (sucesso, erro tratado, ou exceção não prevista) —
      // é o que efetivamente elimina o loading infinito.
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _C.darkest,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [_C.darkest, Color(0xFF10172A), Color(0xFF0B1020)],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: const EdgeInsets.all(32),
                decoration: BoxDecoration(
                  color: _C.bg,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: _C.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.25),
                      blurRadius: 40,
                      offset: const Offset(0, 20),
                    ),
                  ],
                ),
                child: Form(
                  key: _formKey,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 58,
                          height: 58,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [_C.accent, Color(0xFF6366F1)],
                            ),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: const Icon(
                            Icons.forum_rounded,
                            color: Colors.white,
                            size: 30,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Cord',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _C.textHeader,
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _isCreatingAccount
                            ? 'Crie sua conta e comece a conversar.'
                            : 'Seu espaço para conversar e se conectar.',
                        textAlign: TextAlign.center,
                        style:
                            const TextStyle(color: _C.textMuted, fontSize: 14),
                      ),
                      const SizedBox(height: 28),
                      Text(
                        _isCreatingAccount
                            ? 'Criar uma conta'
                            : 'Boas-vindas de volta',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: _C.textHeader,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 22),
                      if (_errorMessage != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: _C.error.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: _C.error),
                          ),
                          child: Text(
                            _errorMessage!,
                            style: const TextStyle(
                              color: Color(0xFFFECdd3),
                              fontSize: 13,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (_isCreatingAccount) ...[
                        TextFormField(
                          controller: _displayNameController,
                          textCapitalization: TextCapitalization.words,
                          maxLength: maxProfileDisplayNameLength,
                          style: const TextStyle(color: _C.textHeader),
                          decoration: _inputDecoration(
                            label: 'Nome de exibição',
                            icon: Icons.person_outline_rounded,
                          ),
                          validator: (value) {
                            if ((value ?? '').trim().isEmpty) {
                              return 'Informe seu nome de exibição.';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 8),
                      ],
                      TextFormField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        autocorrect: false,
                        style: const TextStyle(color: _C.textHeader),
                        decoration: _inputDecoration(
                          label: 'E-mail',
                          icon: Icons.mail_outline_rounded,
                        ),
                        validator: (value) {
                          final trimmed = value?.trim() ?? '';
                          if (trimmed.isEmpty) {
                            return 'Informe seu e-mail.';
                          }
                          if (!_emailRegex.hasMatch(trimmed)) {
                            return 'Informe um e-mail válido (ex: nome@dominio.com).';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _passwordController,
                        obscureText: _obscurePassword,
                        style: const TextStyle(color: _C.textHeader),
                        decoration: _inputDecoration(
                          label: 'Senha',
                          icon: Icons.lock_outline_rounded,
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscurePassword
                                  ? Icons.visibility_off_rounded
                                  : Icons.visibility_rounded,
                            ),
                            onPressed: () => setState(
                              () => _obscurePassword = !_obscurePassword,
                            ),
                          ),
                        ),
                        validator: (value) {
                          if (value == null ||
                              value.length < _minPasswordLength) {
                            return 'Mínimo de $_minPasswordLength caracteres.';
                          }
                          return null;
                        },
                        onFieldSubmitted: (_) => _submit(),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        height: 50,
                        child: ElevatedButton(
                          onPressed: _isSubmitting ? null : _submit,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _C.accent,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor:
                                _C.accent.withValues(alpha: 0.5),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: _isSubmitting
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(
                                  _isCreatingAccount ? 'Criar conta' : 'Entrar',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      TextButton(
                        onPressed: _isSubmitting ? null : _toggleMode,
                        child: Text(
                          _isCreatingAccount
                              ? 'Já tem uma conta? Entrar'
                              : 'Ainda não tem conta? Criar agora',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _C.accent),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
