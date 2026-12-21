// Fails the deployment at validation with a readable message: deploy this module
// only when a parameter combination is not supported. 'message' can never be
// one of the allowed values, so Azure rejects it and shows the message.
@allowed([
  'unsupported parameter combination'
])
param message string
output message string = message
