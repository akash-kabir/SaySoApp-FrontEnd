class SaysoContact {
  final String id;
  final String phoneHash;
  final String name;
  final String? username;
  final String avatarUrl;
  final String identityPublicKey; // Base64 of their X25519 public key
  final String? phoneNumber;
  final String? phonebookName;

  SaysoContact({
    required this.id,
    required this.phoneHash,
    required this.name,
    this.username,
    required this.avatarUrl,
    required this.identityPublicKey,
    this.phoneNumber,
    this.phonebookName,
  });

  SaysoContact copyWith({
    String? id,
    String? phoneHash,
    String? name,
    String? username,
    String? avatarUrl,
    String? identityPublicKey,
    String? phoneNumber,
    String? phonebookName,
  }) {
    return SaysoContact(
      id: id ?? this.id,
      phoneHash: phoneHash ?? this.phoneHash,
      name: name ?? this.name,
      username: username ?? this.username,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      identityPublicKey: identityPublicKey ?? this.identityPublicKey,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      phonebookName: phonebookName ?? this.phonebookName,
    );
  }

  factory SaysoContact.fromJson(Map<String, dynamic> json) {
    return SaysoContact(
      id: json['id'] ?? '',
      phoneHash: json['phone_hash'] ?? '',
      name: json['name'] ?? 'Unknown',
      username: json['username']?.toString(),
      avatarUrl: json['avatar_url'] ?? '',
      identityPublicKey: json['identity_public_key'] ?? '',
      phoneNumber: json['phone_number']?.toString() ?? json['phone']?.toString(),
      phonebookName: json['phonebook_name']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'phone_hash': phoneHash,
    'name': name,
    if (username != null) 'username': username,
    'avatar_url': avatarUrl,
    'identity_public_key': identityPublicKey,
    if (phoneNumber != null) 'phone_number': phoneNumber,
    if (phonebookName != null) 'phonebook_name': phonebookName,
  };
}
