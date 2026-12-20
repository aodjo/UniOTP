'use strict'
async function passwordCredential(email,password) {
  const encode=text=>new TextEncoder().encode(text)
  const material=await crypto.subtle.importKey('raw',encode(password),'PBKDF2',false,['deriveBits'])
  const bits=await crypto.subtle.deriveBits({name:'PBKDF2',salt:encode('UniOTP/password/v1/'+email),
    iterations:600000,hash:'SHA-256'},material,256)
  return Array.from(new Uint8Array(bits),b=>b.toString(16).padStart(2,'0')).join('')
}
