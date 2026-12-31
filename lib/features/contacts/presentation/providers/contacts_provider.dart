import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/contact_model.dart';
import '../../../../services/storage/storage_service.dart';

class ContactsState {
  final bool isLoading;
  final List<SaysoContact> contacts;
  final String? error;

  const ContactsState({
    this.isLoading = false,
    this.contacts = const [],
    this.error,
  });

  ContactsState copyWith({
    bool? isLoading,
    List<SaysoContact>? contacts,
    String? error,
  }) {
    return ContactsState(
      isLoading: isLoading ?? this.isLoading,
      contacts: contacts ?? this.contacts,
      error: error,
    );
  }
}

final contactsProvider = NotifierProvider<ContactsNotifier, ContactsState>(
  () => ContactsNotifier(),
);

class ContactsNotifier extends Notifier<ContactsState> {
  @override
  ContactsState build() {
    // Load from local encrypted Hive cache immediately on boot
    List<SaysoContact> cached = [];
    try {
      cached = StorageService.contactsBox.values.map((e) {
        final map = Map<String, dynamic>.from(e as Map);
        return SaysoContact.fromJson(map);
      }).toList();
    } catch (e) {
      // Ignored if cache is empty or corrupted
    }
    return ContactsState(contacts: cached);
  }

  // Username discovery never requests access to the device address book.
  Future<void> syncContacts({bool force = false}) async {
    if (state.isLoading || state.error != null) {
      state = state.copyWith(isLoading: false);
    }
  }
}
