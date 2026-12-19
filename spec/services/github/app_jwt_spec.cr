require "../../spec_helper"
require "openssl_ext"

describe Vintage::GitHub::AppJwt do
  it "signs a token GitHub accepts: RS256, the app as issuer, under ten minutes" do
    key = OpenSSL::PKey::RSA.new(2048)
    now = Time.utc(2026, 12, 19, 12, 0, 0)
    token = Vintage::GitHub::AppJwt.token("12345", key.to_pem, now)

    payload, header = JWT.decode(token, key.public_key.to_pem, JWT::Algorithm::RS256, validate: false)
    header["alg"].should eq "RS256"
    payload["iss"].should eq "12345"
    payload["iat"].as_i64.should eq (now - 60.seconds).to_unix
    (payload["exp"].as_i64 - payload["iat"].as_i64).should be <= 600
  end
end
