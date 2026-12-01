json.payload do
  json.partial! 'api/v1/accounts/stickers/sticker', sticker: @sticker
end
