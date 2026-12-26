json.array! @participants do |participant|
  json.partial! 'api/v1/models/agent', format: :json, resource: participant.user
  json.shared_access participant.shared_access
end
