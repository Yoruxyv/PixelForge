// Strategic merge patch. Populate both revisions before serving either new HTML
// or its rollback. The original index and the metrics sidecar stay in place.
import assert from 'node:assert/strict';

const [current, next] = process.argv.slice(2);
assert.ok(current && next && current !== next);
const name = 'release-assets';
const initContainers = [current, next].map((image, index) => ({
  name: 'stage-' + index, image, imagePullPolicy: 'IfNotPresent',
  command: ['sh', '-ec', 'cp -R /usr/share/nginx/html/assets/* /bundle/'],
  securityContext: {
    allowPrivilegeEscalation: false, readOnlyRootFilesystem: true,
    capabilities: { drop: ['ALL'] },
  },
  resources: { requests: { cpu: '10m', memory: '8Mi' }, limits: { cpu: '250m', memory: '64Mi' } },
  volumeMounts: [{ name, mountPath: '/bundle' }],
}));
const spec = {
  initContainers,
  volumes: [{ name, emptyDir: { sizeLimit: '128Mi' } }],
  containers: [{
    name: 'frontend',
    volumeMounts: [{ name, mountPath: '/usr/share/nginx/html/assets', readOnly: true }],
  }],
};
console.log(JSON.stringify({ spec: { template: { spec } } }));
