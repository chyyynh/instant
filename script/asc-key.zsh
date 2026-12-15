# Sourced by the release scripts: signs in to Apple with an App Store Connect API key when there is
# one, rather than with the Apple ID signed in to Xcode and the notary profile in the keychain,
# whose sessions expire (and then fail from the command line until signed in again).
#
# Set up once: make a team key in App Store Connect › Users and Access › Integrations, put its
# AuthKey_<id>.p8 in ~/.appstoreconnect/private_keys/, and its IDs in ~/.appstoreconnect/instant.env:
#   ASC_KEY_ID=<key ID>
#   ASC_ISSUER_ID=<issuer ID>
# Sets asc_auth (xcodebuild arguments) and asc_notary (notarytool arguments); both empty without it.
asc_auth=()
asc_notary=()
[[ -f ~/.appstoreconnect/instant.env ]] && source ~/.appstoreconnect/instant.env
if [[ -n ${ASC_KEY_ID:-} && -n ${ASC_ISSUER_ID:-} ]]; then
  asc_key=~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8
  if [[ -f $asc_key ]]; then
    asc_auth=(-authenticationKeyPath $asc_key -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID)
    asc_notary=(--key $asc_key --key-id $ASC_KEY_ID --issuer $ASC_ISSUER_ID)
  fi
fi
