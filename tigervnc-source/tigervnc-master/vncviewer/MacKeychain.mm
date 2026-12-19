#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include "MacKeychain.h"

static NSString* service = @"org.local.tigervnc.retina.credentials";

static NSMutableDictionary* query(const std::string& account, void* keychain)
{
  NSString* name = [NSString stringWithUTF8String:account.c_str()];
  NSMutableDictionary* result = [NSMutableDictionary dictionaryWithDictionary:@{
    (id)kSecClass:(id)kSecClassGenericPassword,
    (id)kSecAttrService:service, (id)kSecAttrAccount:name}];
  if (keychain) result[(id)kSecMatchSearchList] = @[(id)keychain];
  return result;
}

static void statusError(OSStatus status, std::string& error)
{
  CFStringRef text = SecCopyErrorMessageString(status, nullptr);
  if (text) { error = [(NSString*)text UTF8String]; CFRelease(text); }
  else error = std::to_string(status);
}

bool macKeychainLoad(const std::string& account, std::string& user,
                     std::string& password, std::string& error, void* keychain)
{
  @autoreleasepool {
    NSMutableDictionary* q = query(account, keychain);
    q[(id)kSecReturnData] = @YES;
    q[(id)kSecMatchLimit] = (id)kSecMatchLimitOne;
    CFTypeRef result = nullptr;
    OSStatus status = SecItemCopyMatching((CFDictionaryRef)q, &result);
    if (status == errSecItemNotFound) return false;
    if (status != errSecSuccess) { statusError(status,error); return false; }
    id payload = [NSPropertyListSerialization propertyListWithData:(NSData*)result
      options:NSPropertyListImmutable format:NULL error:NULL];
    bool valid = [payload isKindOfClass:[NSDictionary class]] &&
      [payload[@"username"] isKindOfClass:[NSString class]] &&
      [payload[@"password"] isKindOfClass:[NSString class]];
    if (valid) {
      user = [payload[@"username"] UTF8String];
      password = [payload[@"password"] UTF8String];
    } else error = "Invalid TigerVNC Keychain record";
    CFRelease(result);
    return valid;
  }
}

bool macKeychainSave(const std::string& account, const std::string& user,
                     const std::string& password, std::string& error, void* keychain)
{
  @autoreleasepool {
    NSDictionary* payload = @{@"username":[NSString stringWithUTF8String:user.c_str()],
                              @"password":[NSString stringWithUTF8String:password.c_str()]};
    NSData* data = [NSPropertyListSerialization dataWithPropertyList:payload
      format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!data) { error="Unable to encode Keychain record"; return false; }
    NSMutableDictionary* q = query(account,keychain);
    NSDictionary* changes = @{(id)kSecValueData:data};
    OSStatus status = SecItemUpdate((CFDictionaryRef)q,(CFDictionaryRef)changes);
    if (status == errSecItemNotFound) {
      [q removeObjectForKey:(id)kSecMatchSearchList];
      if (keychain) q[(id)kSecUseKeychain] = (id)keychain;
      q[(id)kSecValueData] = data;
      q[(id)kSecAttrLabel] = [@"TigerVNC Retina — " stringByAppendingString:
                             [NSString stringWithUTF8String:account.c_str()]];
      status = SecItemAdd((CFDictionaryRef)q,nullptr);
    }
    if (status != errSecSuccess) { statusError(status,error); return false; }
    return true;
  }
}

void macKeychainRemove(const std::string& account, void* keychain)
{
  @autoreleasepool { SecItemDelete((CFDictionaryRef)query(account,keychain)); }
}
