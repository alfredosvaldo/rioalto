#!/bin/sh
# infra/deploy.sh   sube el sitio a S3 + CloudFront (stack rio-alto-sitio) y apunta empresasrioalto.cl y www a CloudFront.
# Requiere el certificado emitido (NIC Chile ya apuntando a Route 53).
set -eu
cd "$(dirname "$0")/.."
export AWS_PROFILE="${AWS_PROFILE:-wedding-admin}" AWS_REGION=us-east-1 AWS_PAGER=""
STACK=rio-alto-sitio ZONE=Z09524813DGNVMN9MG6O3

aws cloudformation deploy --stack-name $STACK --template-file infra/sitio.yaml --no-fail-on-empty-changeset --tags Application=rio-alto-web
out() { aws cloudformation describe-stacks --stack-name $STACK --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text; }
B=$(out Bucket) CF=$(out Cname)

# Assets un dia en cache; HTML y robots/sitemap siempre frescos.
aws s3 sync assets "s3://$B/assets" --delete --cache-control "max-age=86400"
for f in index.html en/index.html robots.txt sitemap.xml; do aws s3 cp "$f" "s3://$B/$f" --cache-control no-cache; done
aws cloudfront create-invalidation --distribution-id "$(out DistributionId)" --paths '/*' --query Invalidation.Id --output text

# Apex y www: alias a CloudFront (reemplaza las IP de Hostinger). Z2FDTNDATAQYW2 = zona fija de CloudFront.
cat > /tmp/rioalto-dns.json <<EOF
{"Changes":[
$(for n in empresasrioalto.cl www.empresasrioalto.cl; do for t in A AAAA; do printf '{"Action":"UPSERT","ResourceRecordSet":{"Name":"%s.","Type":"%s","AliasTarget":{"HostedZoneId":"Z2FDTNDATAQYW2","DNSName":"%s.","EvaluateTargetHealth":false}}},\n' $n $t "$CF"; done; done | sed '$ s/,$//')
]}
EOF
# www hoy es CNAME a Hostinger: se borra antes de crear el alias.
aws route53 list-resource-record-sets --hosted-zone-id $ZONE --query "ResourceRecordSets[?Name=='www.empresasrioalto.cl.' && Type=='CNAME']" --output json \
  | python3 -c 'import json,sys; r=json.load(sys.stdin); print(json.dumps({"Changes":[{"Action":"DELETE","ResourceRecordSet":x} for x in r]}) if r else "")' > /tmp/rioalto-www.json
[ -s /tmp/rioalto-www.json ] && aws route53 change-resource-record-sets --hosted-zone-id $ZONE --change-batch file:///tmp/rioalto-www.json --query ChangeInfo.Status --output text
aws route53 change-resource-record-sets --hosted-zone-id $ZONE --change-batch file:///tmp/rioalto-dns.json --query ChangeInfo.Status --output text
echo "Listo: https://empresasrioalto.cl"
