# Psi Knowledge

A tiny token-protected API and Firestore store shared by the Psi stack. Cloud Run is request-based and scales to zero; Firestore is on the free tier. The current $5/month project alert is a notification guardrail, not a hard cap.

The runtime service account needs `roles/datastore.user` and `roles/serviceusage.serviceUsageConsumer`; the latter is what Firestore data calls require in this project.

## Deploy

```bash
gcloud run deploy psi-knowledge \
  --source services/psi-knowledge \
  --region us-west1 \
  --allow-unauthenticated \
  --min-instances 0 --max-instances 1 \
  --memory 256Mi --cpu 1 \
  --set-secrets PSI_KNOWLEDGE_TOKEN=psi-knowledge-token:latest
```

Every `/v1/*` call needs `Authorization: Bearer $PSI_KNOWLEDGE_TOKEN`. `GET /health` is public.

## Client config

Local tools read the URL from `~/.psi/knowledge/url` and the token from `~/.psi/knowledge/token` (mode 600). Do not put the token in git.
