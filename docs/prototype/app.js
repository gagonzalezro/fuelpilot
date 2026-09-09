const fuelData = {
  U91: { price: '1.839', saving: '$3.10', change: '−6.2¢ vs. promedio' },
  U95: { price: '1.969', saving: '$2.85', change: '−4.8¢ vs. promedio' },
  U98: { price: '2.089', saving: '$2.20', change: '−3.6¢ vs. promedio' },
  Diesel: { price: '1.949', saving: '$3.65', change: '−7.1¢ vs. promedio' },
};

const heroPrice = document.querySelector('#heroPrice');
const heroSaving = document.querySelector('#heroSaving');
const priceChange = document.querySelector('.price-change');
const toast = document.querySelector('#toast');
let toastTimer;

function showToast(message) {
  toast.textContent = message;
  toast.classList.add('is-visible');
  window.clearTimeout(toastTimer);
  toastTimer = window.setTimeout(() => toast.classList.remove('is-visible'), 3000);
}

document.querySelectorAll('.fuel-tab').forEach((tab) => {
  tab.addEventListener('click', () => {
    document.querySelectorAll('.fuel-tab').forEach((item) => {
      const active = item === tab;
      item.classList.toggle('is-active', active);
      item.setAttribute('aria-selected', String(active));
    });
    const data = fuelData[tab.dataset.fuel];
    heroPrice.textContent = data.price;
    heroSaving.textContent = data.saving;
    priceChange.textContent = data.change;
    showToast(`Mostrando precios de ${tab.dataset.fuel}`);
  });
});

document.querySelectorAll('.mode-button').forEach((button) => {
  button.addEventListener('click', () => {
    document.querySelectorAll('.mode-button').forEach((item) => item.classList.remove('is-active'));
    button.classList.add('is-active');
    if (button.dataset.mode === 'route') {
      showToast('Ruta activa: busca estaciones con un desvío máximo de 5 minutos');
    } else {
      showToast('Buscando estaciones alrededor de tu ubicación');
    }
  });
});

const voiceButton = document.querySelector('#voiceButton');
voiceButton.addEventListener('click', () => {
  const listening = voiceButton.classList.toggle('is-listening');
  voiceButton.setAttribute('aria-pressed', String(listening));
  if (listening) {
    showToast('Escuchando… prueba: “busca gasolina barata en mi ruta”');
    window.setTimeout(() => {
      voiceButton.classList.remove('is-listening');
      voiceButton.setAttribute('aria-pressed', 'false');
    }, 2600);
  } else {
    showToast('Búsqueda por voz cancelada');
  }
});

const detailsButton = document.querySelector('#detailsButton');
const detailsPanel = document.querySelector('#detailsPanel');
detailsButton.addEventListener('click', () => {
  const expanded = detailsButton.getAttribute('aria-expanded') === 'true';
  detailsButton.setAttribute('aria-expanded', String(!expanded));
  detailsPanel.hidden = expanded;
});

document.querySelector('.save-button').addEventListener('click', (event) => {
  const button = event.currentTarget;
  const saved = button.classList.toggle('is-saved');
  button.textContent = saved ? '♥' : '♡';
  button.setAttribute('aria-pressed', String(saved));
  showToast(saved ? 'Caltex Barton guardada' : 'Caltex Barton eliminada de guardadas');
});

document.querySelectorAll('.navigate-button').forEach((button) => {
  button.addEventListener('click', () => {
    showToast('Abriendo navegación a Caltex Barton');
    window.setTimeout(() => {
      window.location.href = 'https://maps.apple.com/?address=Caltex%20Barton%2C%20Canberra';
    }, 500);
  });
});

document.querySelectorAll('.station-row').forEach((row) => {
  row.addEventListener('click', () => {
    document.querySelectorAll('.station-row').forEach((item) => item.classList.remove('is-selected'));
    row.classList.add('is-selected');
    showToast(`${row.dataset.station}: $${row.dataset.price}/L seleccionado`);
  });
});

document.querySelector('#locationButton').addEventListener('click', () => showToast('Ubicación actual: Canberra Civic · radio de 10 km'));
document.querySelector('#mapListButton').addEventListener('click', () => document.querySelector('#nearby-title').scrollIntoView({ behavior: 'smooth', block: 'center' }));

document.querySelectorAll('.nav-item').forEach((item) => {
  item.addEventListener('click', () => {
    document.querySelectorAll('.nav-item').forEach((nav) => nav.classList.remove('is-active'));
    item.classList.add('is-active');
    const labels = { search: 'Búsqueda actualizada', route: 'Tu ruta estará aquí cuando añadas un destino', saved: 'Tus estaciones guardadas aparecerán aquí', profile: 'Preferencias del vehículo y descuentos' };
    showToast(labels[item.dataset.nav]);
  });
});
