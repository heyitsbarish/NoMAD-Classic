//
//  KeychainUtil.swift
//  NoMAD
//
//  Created by Joel Rennich on 8/7/16.
//  Copyright © 2016 Trusource Labs. All rights reserved.
//

// class to manage all keychain interaction

import Cocoa
import Security

struct certDates {
    var serial : String
    var expireDate : Date
}

class KeychainUtil {

    var myErr: OSStatus
    let serviceName = "NoMAD"
    var passLength: UInt32 = 0
    var passPtr: UnsafeMutableRawPointer? = nil

    var myKeychainItem: SecKeychainItem?

    init() {
        myErr = 0
    }

    // find if there is an existing account password and return it or throw

    func findPassword(_ name: String) throws -> String {

        myErr = SecKeychainFindGenericPassword(nil, UInt32(serviceName.utf8.count), serviceName, UInt32(name.utf8.count), name, &passLength, &passPtr, &myKeychainItem)

        if myErr == OSStatus(errSecSuccess) {
            let password = NSString(bytes: passPtr!, length: Int(passLength), encoding: String.Encoding.utf8.rawValue)
            return password as! String
        } else {
            if myErr != errSecItemNotFound {
                myLogger.logit(.base, message: "Unable to read keychain item: " + KeychainUtil.describe(myErr))
            }
            throw NoADError.noStoredPassword
        }
    }

    // set the password

    func setPassword(_ name: String, pass: String) -> OSStatus {

        myErr = SecKeychainAddGenericPassword(nil, UInt32(serviceName.utf8.count), serviceName, UInt32(name.utf8.count), name, UInt32(pass.utf8.count), pass, nil)

        return myErr
    }
    
    // update the password
    //
    // Any existing item is replaced, not modified, so that the new item's access
    // list trusts this build of the app.

    func updatePassword(_ name: String, pass: String) -> Bool {
        let deleteStatus = deleteExisting(name)
        if deleteStatus != errSecSuccess && deleteStatus != errSecItemNotFound {
            myLogger.logit(LogLevel.base, message: "Unable to remove old keychain item: " + KeychainUtil.describe(deleteStatus))
        }
        myErr = setPassword(name, pass: pass)
        if myErr == errSecSuccess {
            return true
        } else {
            myLogger.logit(LogLevel.base, message: "Unable to update keychain password: " + KeychainUtil.describe(myErr))
            return false
        }
    }

    // delete the item without reading its password. Asking for the password would
    // fail, or prompt, when the item was created by a differently signed NoMAD.

    private func deleteExisting(_ name: String) -> OSStatus {
        var item: SecKeychainItem?
        myErr = SecKeychainFindGenericPassword(nil, UInt32(serviceName.utf8.count), serviceName, UInt32(name.utf8.count), name, nil, nil, &item)
        if myErr == errSecSuccess, let item = item {
            myErr = SecKeychainItemDelete(item)
        }
        return myErr
    }

    static func describe(_ status: OSStatus) -> String {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown error"
        return "\(text) (\(status))"
    }

    // tell the user their password wasn't saved

    static func showSaveError(_ status: OSStatus) {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "NoMAD couldn't save your password in the keychain."
            alert.informativeText = "You won't be signed in automatically next time.\n\n" + describe(status)
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    // check to see if the deafult Keychain is locked
    
    func checkLockedKeychain() -> Bool {
        
        var myKeychain: SecKeychain?
        var myKeychainStatus = SecKeychainStatus()
        
        // get the default keychain
        
        myErr = SecKeychainCopyDefault(&myKeychain)
        
        if myErr == OSStatus(errSecSuccess) {
            
            myErr = SecKeychainGetStatus(myKeychain, &myKeychainStatus)
            
            if Int(myKeychainStatus) == 2 {
                myLogger.logit(.debug, message: "Keychain is locked")
                return true
            }
            myLogger.logit(.debug, message: "Keychain is unlocked")
            return false
        } else {
            myLogger.logit(.debug, message: "Error checking to see if the Keychain is locked, assuming it is.")
            return true
        }
    }

    // convience functions

    func findAndDelete(_ name: String) -> Bool {
        return deleteExisting(name) == errSecSuccess
    }

    // return the last expiration date for any certs that match the domain and user

    func findCertExpiration(_ identifier: String, defaultNamingContext: String) -> Date? {

        var matchingCerts = [certDates]()
        var myCert: SecCertificate? = nil
        var searchReturn: AnyObject? = nil
        var lastExpire = Date.distantPast

        // create a search dictionary to find Identitys with Private Keys and returning all matches

        /*
         @constant kSecMatchIssuers Specifies a dictionary key whose value is a
         CFArray of X.500 names (of type CFDataRef). If provided, returned
         certificates or identities will be limited to those whose
         certificate chain contains one of the issuers provided in this list.
         */

        // build our search dictionary 
        
        let identitySearchDict: [String:AnyObject] = [
            kSecClass as String: kSecClassIdentity,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate as AnyObject,

            // this matches e-mail address
            //kSecMatchEmailAddressIfPresent as String : identifier as CFString,
            
            // this matches Common Name
            //kSecMatchSubjectContains as String : identifier as CFString,
            
            kSecReturnRef as String: true as AnyObject,
            kSecMatchLimit as String : kSecMatchLimitAll as AnyObject
        ]

        myErr = 0


        // look for all matches

        myErr = SecItemCopyMatching(identitySearchDict as CFDictionary, &searchReturn)

        if myErr != 0 {
            myLogger.logit(.base, message: "Error getting Certificates.")
            return nil
        }

        let foundCerts = searchReturn as! CFArray as Array

        if foundCerts.count == 0 {
            myLogger.logit(.info, message: "No certificates found.")
            return nil
        }

        for cert in foundCerts {

            myErr = SecIdentityCopyCertificate(cert as! SecIdentity, &myCert)

            if myErr != 0 {
                myLogger.logit(.base, message: "Error getting Certificate references.")
                return nil
            }
                    
                    // get the full OID set for the cert
                    
                    let myOIDs : NSDictionary = SecCertificateCopyValues(myCert!, nil, nil)!

            // look at the NT Principal name

            if myOIDs["2.5.29.17"] != nil {
                let SAN = myOIDs["2.5.29.17"] as! NSDictionary
                let SANValues = SAN["value"]! as! NSArray
                for values in SANValues {
                    let value = values as! NSDictionary
                    if String(describing: value["label"]!) == "1.3.6.1.4.1.311.20.2.3" {
                        if let myNTPrincipal = value["value"] {
                            // we have an NT Principal, let's see if it's Kerberos Principal we're looking for
                            myLogger.logit(.debug, message: "Certificate NT Principal: " + String(describing: myNTPrincipal) )
                            if String(describing: myNTPrincipal) == identifier {
myLogger.logit(.debug, message: "Found cert match")


                                                // we have a match now gather the expire date and the serial

                                                let expireOID : NSDictionary = myOIDs["2.5.29.24"]! as! NSDictionary
                                                let expireDate = expireOID["value"]! as! Date

                                                // this finds the serial

                                                let serialDict : NSDictionary = myOIDs["2.16.840.1.113741.2.1.1.1.3"]! as! NSDictionary
                                                let serial = serialDict["value"]! as! String

                                                // pack the data up into a certDate

                                                let certificate = certDates( serial: serial, expireDate: expireDate)

                                                if lastExpire.timeIntervalSinceNow < expireDate.timeIntervalSinceNow {
                                                    lastExpire = expireDate
                                                }
                                                
                                                // append to the list
                                                
                                                matchingCerts.append(certificate)

                            } else {
myLogger.logit(.debug, message: "Certificate doesn't match current user principal.")
                            }
                        }

                    }
                }
            }
            }
        myLogger.logit(.debug, message: "Found " + String(matchingCerts.count) + " certificates.")
        myLogger.logit(.debug, message: "Found certificates: " + String(describing: matchingCerts) )
        return lastExpire
    }
}
