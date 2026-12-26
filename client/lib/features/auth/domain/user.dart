/// A user, exactly as the server stores it in the "user" table.
/// The password is not part of this model: the server keeps it as a hash and
/// never sends it to the client.
class User {
  const User({required this.id, required this.username, this.role = 'user'});

  final int id;
  final String username;

  /// The account's role: `admin` or `user`. A server that does not send a role
  /// yet reads as a plain user, which is the safe default.
  final String role;

  bool get isAdmin => role == 'admin';

  // JSON numbers arrive as double on the web, so the cast goes through num.
  factory User.fromJson(Map<String, dynamic> json) => User(
    id: (json['id'] as num).toInt(),
    username: json['username'] as String,
    role: json['role'] as String? ?? 'user',
  );
}
