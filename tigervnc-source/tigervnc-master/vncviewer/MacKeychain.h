#ifndef TIGERVNC_MAC_KEYCHAIN_H
#define TIGERVNC_MAC_KEYCHAIN_H
#include <string>

// The optional keychain argument is used only by isolated integration tests.
bool macKeychainLoad(const std::string& account, std::string& user,
                     std::string& password, std::string& error, void* keychain=nullptr);
bool macKeychainSave(const std::string& account, const std::string& user,
                     const std::string& password, std::string& error, void* keychain=nullptr);
void macKeychainRemove(const std::string& account, void* keychain=nullptr);
#endif
