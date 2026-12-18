const amounts = Array.from(document.querySelectorAll('.trip input'))
const result = document.querySelector('.trip output')
const reset = document.querySelector('.trip button')
function updateTrip() {
  if (amounts.some(input => !input.validity.valid)) {
    result.textContent = 'Enter each cost from $0 to $99,999 with up to two decimal places.'
    return
  }
  const [one, split, extra] = amounts.map(input => Math.round(input.valueAsNumber * 100))
  const net = one - split - extra
  const dollars = '$' + (Math.abs(net) / 100).toFixed(2)
  result.textContent = net > 0 ? 'Two stops save you ' + dollars :
    net < 0 ? 'One stop saves you ' + dollars : 'Both trips cost the same.'
}
amounts.forEach(input => input.addEventListener('input', updateTrip))
reset.hidden = false
reset.addEventListener('click', () => {
  amounts.forEach(input => { input.value = input.defaultValue })
  updateTrip()
})
updateTrip()
