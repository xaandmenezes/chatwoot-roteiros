json.payload do
  json.partial! 'api/v1/accounts/catalogs/catalog', catalog: @catalog
end
